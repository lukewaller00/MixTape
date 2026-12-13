import Foundation
import MultipeerConnectivity
import Network
import NetworkExtension
import UIKit

/// iOS Stage 2 transport layer:
/// 1. Same-LAN Bonjour (`_cdburn._tcp`) advertise & browse via `NWBrowser` + DNS-SD `NetService`
///    address resolution (strictly zero TCP handshake probes) with TXT records
///    (`ver`, `nonce`, `sid`, `role`, `os`, `name`, `caps`).
/// 2. Off-grid iOS <-> iOS `MultipeerConnectivity` (AWDL) exposed via the Pigeon byte-pipe
///    (`openP2pChannel` / `writeP2pChannel` / `closeP2pChannel` using `MCSession.startStream`)
///    with a per-channel serial write queue for strict frame ordering.
/// 3. Off-grid iOS <-> Android hotspot auto-join & cleanup via `NEHotspotConfigurationManager`.
/// 4. Progressive `#available(iOS 26.0, *)` Wi-Fi Aware capability hook.
final class BurnIosNetworkManager: NSObject,
  NetServiceDelegate,
  MCNearbyServiceAdvertiserDelegate,
  MCNearbyServiceBrowserDelegate,
  MCSessionDelegate {

  private final class P2pStreamChannel {
    let channelId: String
    let peer: MCPeerID
    let writeQueue: DispatchQueue
    var outputStream: OutputStream?
    var inputStream: InputStream?
    var closed = false

    init(channelId: String, peer: MCPeerID) {
      self.channelId = channelId
      self.peer = peer
      self.writeQueue = DispatchQueue(label: "com.burndrop.p2p.write.\(channelId)")
    }
  }

  private let stateLock = NSLock()
  private let netQueue = DispatchQueue(label: "com.burndrop.network")
  private let readQueue = DispatchQueue(label: "com.burndrop.p2p.read", attributes: .concurrent)

  // Bonjour (`_cdburn._tcp`)
  private var nwBrowser: NWBrowser?
  private var bonjourAdvertiser: NetService?
  private var resolvingNetServices: [String: NetService] = [:]
  private var resolvingTxtRecords: [String: [String: String]] = [:]
  private var bonjourServiceToPeerId: [String: String] = [:]
  private var localNonceHex: String = ""

  // MultipeerConnectivity (AWDL iOS <-> iOS)
  private var localMcPeerId: MCPeerID?
  private var mcSession: MCSession?
  private var mcAdvertiser: MCNearbyServiceAdvertiser?
  private var mcBrowser: MCNearbyServiceBrowser?
  private var discoveredMcPeers: [String: MCPeerID] = [:]
  private var pendingOpenCompletions: [String: (Result<String, Error>) -> Void] = [:]
  private var activeChannels: [String: P2pStreamChannel] = [:]
  private var peerToChannelId: [String: String] = [:]

  private let onPeerDiscovered: (DiscoveredPeer) -> Void
  private let onPeerLost: (String) -> Void
  private let onP2pChannelOpened: (String, String) -> Void
  private let onP2pChannelData: (String, Data) -> Void
  private let onP2pChannelClosed: (String, String?) -> Void
  private let onLinkStateChanged: (String, String?) -> Void
  private let onError: (String, String) -> Void

  init(
    onPeerDiscovered: @escaping (DiscoveredPeer) -> Void,
    onPeerLost: @escaping (String) -> Void,
    onP2pChannelOpened: @escaping (String, String) -> Void,
    onP2pChannelData: @escaping (String, Data) -> Void,
    onP2pChannelClosed: @escaping (String, String?) -> Void,
    onLinkStateChanged: @escaping (String, String?) -> Void,
    onError: @escaping (String, String) -> Void
  ) {
    self.onPeerDiscovered = onPeerDiscovered
    self.onPeerLost = onPeerLost
    self.onP2pChannelOpened = onP2pChannelOpened
    self.onP2pChannelData = onP2pChannelData
    self.onP2pChannelClosed = onP2pChannelClosed
    self.onLinkStateChanged = onLinkStateChanged
    self.onError = onError
    super.init()
  }

  /// Progressive iOS 26+ Wi-Fi Aware (NAN 4.0) capability hook.
  var isWifiAwareSupported: Bool {
    if #available(iOS 26.0, *) {
      // Wi-Fi Aware requires both iOS 26+ runtime and the `com.apple.developer.wifi-aware` entitlement.
      return false
    }
    return false
  }

  // MARK: - Bonjour (`_cdburn._tcp`) & Multipeer Discovery

  func startDiscovery(config: DiscoveryConfig) {
    stopDiscovery()

    stateLock.lock()
    localNonceHex = config.sessionNonceHex.lowercased()
    stateLock.unlock()

    if config.enableMdns {
      startBonjour(config: config)
    }
    startMultipeer(config: config)
  }

  func stopDiscovery() {
    nwBrowser?.cancel()
    nwBrowser = nil

    stateLock.lock()
    let pendingResolvers = Array(resolvingNetServices.values)
    resolvingNetServices.removeAll()
    resolvingTxtRecords.removeAll()
    bonjourServiceToPeerId.removeAll()
    discoveredMcPeers.removeAll()
    let pendingOpens = Array(pendingOpenCompletions.values)
    pendingOpenCompletions.removeAll()
    stateLock.unlock()

    for cb in pendingOpens {
      cb(.failure(PigeonError(code: "DISCOVERY_STOPPED", message: "Discovery stopped", details: nil)))
    }

    DispatchQueue.main.async { [weak self] in
      self?.bonjourAdvertiser?.stop()
      self?.bonjourAdvertiser = nil
      for svc in pendingResolvers {
        svc.delegate = nil
        svc.stop()
      }
    }

    mcAdvertiser?.stopAdvertisingPeer()
    mcAdvertiser = nil
    mcBrowser?.stopBrowsingForPeers()
    mcBrowser = nil
  }

  private func startBonjour(config: DiscoveryConfig) {
    let shortNonce = String(config.sessionNonceHex.lowercased().prefix(8))
    let port = config.tcpPort > 0 ? Int32(config.tcpPort) : 9

    var txtDict: [String: Data] = [
      "ver": Data("1".utf8),
      "nonce": Data(shortNonce.utf8),
      "role": Data((config.role == .send ? "send" : "recv").utf8),
      "os": Data("ios".utf8),
      "caps": Data(String(config.capabilitiesMask).utf8),
      "name": BurnProtocolConstants.truncateUtf8(config.deviceName, maxBytes: BurnProtocolConstants.maxDeviceLabelBytes),
    ]
    if let sid = config.sessionId, !sid.isEmpty {
      txtDict["sid"] = Data(sid.lowercased().utf8)
    }

    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      let service = NetService(
        domain: "local.",
        type: "\(BurnProtocolConstants.bonjourServiceType).",
        name: "BurnDrop-\(shortNonce)",
        port: port
      )
      service.setTXTRecord(NetService.data(fromTXTRecord: txtDict))
      service.publish()
      self.bonjourAdvertiser = service
    }

    let params = NWParameters()
    params.includePeerToPeer = true
    let descriptor = NWBrowser.Descriptor.bonjourWithTXTRecord(
      type: BurnProtocolConstants.bonjourServiceType,
      domain: "local."
    )
    let browser = NWBrowser(for: descriptor, using: params)
    browser.browseResultsChangedHandler = { [weak self] _, changes in
      guard let self = self else { return }
      for change in changes {
        switch change {
        case .added(let result):
          self.handleBonjourResultAdded(result)
        case .removed(let result):
          if case .service(let name, _, _, _) = result.endpoint {
            self.handleBonjourResultRemoved(name: name)
          }
        default:
          break
        }
      }
    }
    browser.stateUpdateHandler = { [weak self] state in
      if case .failed(let err) = state {
        self?.onError("BONJOUR_FAILED", err.localizedDescription)
      }
    }
    browser.start(queue: netQueue)
    nwBrowser = browser
  }

  private func handleBonjourResultAdded(_ result: NWBrowser.Result) {
    guard case .service(let name, let type, let domain, _) = result.endpoint else { return }

    var txtMap: [String: String] = [:]
    if case .bonjour(let txtRecord) = result.metadata {
      for key in ["ver", "nonce", "sid", "role", "os", "name", "caps"] {
        if let entry = txtRecord.getEntry(for: key),
           case .string(let val) = entry {
          txtMap[key] = val
        }
      }
    }

    let nonce = (txtMap["nonce"] ?? "").lowercased()
    stateLock.lock()
    let localNonce = localNonceHex
    stateLock.unlock()
    if !nonce.isEmpty && nonce == localNonce {
      return
    }

    // Resolve SRV + A/AAAA purely via DNS-SD (`NetService.resolve`) — never opens a TCP socket to Sender.
    let serviceType = type.hasSuffix(".") ? type : "\(type)."
    let serviceDomain = domain.isEmpty ? "local." : (domain.hasSuffix(".") ? domain : "\(domain).")

    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      let netService = NetService(domain: serviceDomain, type: serviceType, name: name)
      netService.delegate = self

      self.stateLock.lock()
      let previous = self.resolvingNetServices.removeValue(forKey: name)
      self.resolvingNetServices[name] = netService
      self.resolvingTxtRecords[name] = txtMap
      self.stateLock.unlock()

      previous?.delegate = nil
      previous?.stop()
      netService.resolve(withTimeout: 5.0)
    }
  }

  private func handleBonjourResultRemoved(name: String) {
    stateLock.lock()
    let lostId = bonjourServiceToPeerId.removeValue(forKey: name) ?? "mdns:\(name)"
    let resolver = resolvingNetServices.removeValue(forKey: name)
    resolvingTxtRecords.removeValue(forKey: name)
    stateLock.unlock()

    if let resolver = resolver {
      DispatchQueue.main.async {
        resolver.delegate = nil
        resolver.stop()
      }
    }
    onPeerLost(lostId)
  }

  // MARK: - NetServiceDelegate (DNS-SD Resolution)

  func netServiceDidResolveAddress(_ sender: NetService) {
    let name = sender.name
    stateLock.lock()
    var txtMap = resolvingTxtRecords[name] ?? [:]
    let localNonce = localNonceHex
    stateLock.unlock()

    if let txtData = sender.txtRecordData() {
      let rawDict = NetService.dictionary(fromTXTRecord: txtData)
      for (k, v) in rawDict {
        if let str = String(data: v, encoding: .utf8), !str.isEmpty {
          txtMap[k] = str
        }
      }
    }

    let nonce = (txtMap["nonce"] ?? "").lowercased()
    if !nonce.isEmpty && nonce == localNonce {
      cleanupResolver(name: name, sender: sender)
      return
    }

    guard let resolvedHost = selectBestAddress(from: sender.addresses) else {
      cleanupResolver(name: name, sender: sender)
      return
    }
    let resolvedPort: Int64? = (sender.port > 0 && sender.port != 9) ? Int64(sender.port) : nil
    let roleStr = (txtMap["role"] ?? "send").lowercased()
    let osStr = (txtMap["os"] ?? "unknown").lowercased()
    let peerId = nonce.isEmpty ? "mdns:\(name)" : "mdns:\(nonce)"

    stateLock.lock()
    bonjourServiceToPeerId[name] = peerId
    stateLock.unlock()

    let os: TransportOs = osStr == "ios" ? .ios : (osStr == "android" ? .android : .unknown)
    let role: TransportRole = (roleStr == "recv" || roleStr == "receive") ? .receive : .send

    onPeerDiscovered(
      DiscoveredPeer(
        peerId: peerId,
        displayName: txtMap["name"] ?? name,
        os: os,
        role: role,
        capabilitiesMask: Int64(txtMap["caps"] ?? "0") ?? 0,
        sessionId: txtMap["sid"],
        sessionNonceHex: nonce,
        transportHint: .mdns,
        rssi: nil,
        distanceMeters: nil,
        lanHost: resolvedHost,
        lanPort: resolvedPort
      )
    )
    cleanupResolver(name: name, sender: sender)
  }

  func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
    cleanupResolver(name: sender.name, sender: sender)
  }

  private func cleanupResolver(name: String, sender: NetService) {
    stateLock.lock()
    if resolvingNetServices[name] === sender {
      resolvingNetServices.removeValue(forKey: name)
      resolvingTxtRecords.removeValue(forKey: name)
    }
    stateLock.unlock()
    sender.delegate = nil
    sender.stop()
  }

  private func selectBestAddress(from addresses: [Data]?) -> String? {
    guard let addresses = addresses else { return nil }
    var ipv6Fallback: String?

    for addrData in addresses {
      var hostBuf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
      var family: sa_family_t = 0
      let ok: Bool = addrData.withUnsafeBytes { rawPtr in
        guard let sa = rawPtr.baseAddress?.assumingMemoryBound(to: sockaddr.self) else {
          return false
        }
        family = sa.pointee.sa_family
        guard family == sa_family_t(AF_INET) || family == sa_family_t(AF_INET6) else {
          return false
        }
        return getnameinfo(
          sa,
          socklen_t(addrData.count),
          &hostBuf,
          socklen_t(hostBuf.count),
          nil,
          0,
          NI_NUMERICHOST
        ) == 0
      }
      if !ok { continue }
      let ip = String(cString: hostBuf).components(separatedBy: "%").first ?? ""
      if ip.isEmpty || ip == "127.0.0.1" || ip == "::1" { continue }
      if family == sa_family_t(AF_INET) {
        return ip
      }
      if ipv6Fallback == nil {
        ipv6Fallback = ip
      }
    }
    return ipv6Fallback
  }

  // MARK: - MultipeerConnectivity (AWDL Off-Grid Byte-Pipe)

  private func startMultipeer(config: DiscoveryConfig) {
    let display = String(config.deviceName.prefix(32)).isEmpty ? UIDevice.current.name : String(config.deviceName.prefix(32))
    let peerId = MCPeerID(displayName: display)
    localMcPeerId = peerId

    let session = MCSession(peer: peerId, securityIdentity: nil, encryptionPreference: .required)
    session.delegate = self
    mcSession = session

    var discoveryInfo: [String: String] = [
      "nonce": String(config.sessionNonceHex.lowercased().prefix(8)),
      "role": config.role == .send ? "send" : "recv",
      "os": "ios",
    ]
    if let sid = config.sessionId, !sid.isEmpty {
      discoveryInfo["sid"] = sid.lowercased()
    }

    let advertiser = MCNearbyServiceAdvertiser(
      peer: peerId,
      discoveryInfo: discoveryInfo,
      serviceType: BurnProtocolConstants.multipeerServiceType
    )
    advertiser.delegate = self
    advertiser.startAdvertisingPeer()
    mcAdvertiser = advertiser

    let browser = MCNearbyServiceBrowser(
      peer: peerId,
      serviceType: BurnProtocolConstants.multipeerServiceType
    )
    browser.delegate = self
    browser.startBrowsingForPeers()
    mcBrowser = browser
  }

  func openP2pChannel(peerId: String, completion: @escaping (Result<String, Error>) -> Void) {
    stateLock.lock()
    let targetPeer = discoveredMcPeers[peerId]
    stateLock.unlock()

    guard let session = mcSession, let browser = mcBrowser, let targetPeer = targetPeer else {
      completion(.failure(PigeonError(code: "PEER_NOT_FOUND", message: "Multipeer peer \(peerId) not found", details: nil)))
      return
    }

    if session.connectedPeers.contains(targetPeer) {
      do {
        let channelId = try startMultipeerStream(session: session, peer: targetPeer)
        completion(.success(channelId))
      } catch {
        completion(.failure(PigeonError(code: "P2P_STREAM_FAILED", message: error.localizedDescription, details: nil)))
      }
      return
    }

    stateLock.lock()
    let superseded = pendingOpenCompletions.removeValue(forKey: targetPeer.displayName)
    pendingOpenCompletions[targetPeer.displayName] = completion
    stateLock.unlock()

    superseded?(.failure(PigeonError(code: "P2P_SUPERSEDED", message: "Superseded by newer openP2pChannel request", details: nil)))
    browser.invitePeer(targetPeer, to: session, withContext: nil, timeout: 20)
  }

  func writeP2pChannel(channelId: String, data: Data, completion: @escaping (Result<Void, Error>) -> Void) {
    stateLock.lock()
    let channel = activeChannels[channelId]
    let isClosed = channel?.closed ?? true
    let outStream = channel?.outputStream
    stateLock.unlock()

    guard let channel = channel, !isClosed, let outStream = outStream else {
      completion(.failure(PigeonError(code: "CHANNEL_CLOSED", message: "P2P channel \(channelId) closed", details: nil)))
      return
    }

    // Per-channel serial writeQueue guarantees ordered, non-interleaved wire framing.
    channel.writeQueue.async { [weak self] in
      guard let self = self else {
        completion(.failure(PigeonError(code: "CHANNEL_CLOSED", message: "Transport disposed", details: nil)))
        return
      }
      let total = data.count
      var writtenTotal = 0
      var writeError: Error?

      data.withUnsafeBytes { rawBuf in
        guard let basePtr = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return }
        while writtenTotal < total {
          self.stateLock.lock()
          let closedNow = channel.closed
          self.stateLock.unlock()
          if closedNow {
            writeError = PigeonError(code: "CHANNEL_CLOSED", message: "P2P channel \(channelId) closed during write", details: nil)
            break
          }

          if !outStream.hasSpaceAvailable {
            Thread.sleep(forTimeInterval: 0.002)
            continue
          }
          let n = outStream.write(basePtr.advanced(by: writtenTotal), maxLength: total - writtenTotal)
          if n < 0 {
            writeError = outStream.streamError ?? PigeonError(code: "P2P_WRITE_FAILED", message: "Multipeer stream write error", details: nil)
            break
          } else if n == 0 {
            writeError = PigeonError(code: "CHANNEL_CLOSED", message: "Multipeer output stream reached EOF before completing write", details: nil)
            break
          }
          writtenTotal += n
        }
      }

      if writeError == nil && writtenTotal < total {
        writeError = PigeonError(code: "CHANNEL_CLOSED", message: "Incomplete P2P write (\(writtenTotal)/\(total) bytes)", details: nil)
      }

      if let err = writeError {
        self.closeP2pChannelInternal(channelId: channelId, reason: err.localizedDescription)
        completion(.failure(err))
      } else {
        completion(.success(()))
      }
    }
  }

  func closeP2pChannel(channelId: String) {
    closeP2pChannelInternal(channelId: channelId, reason: "closed_by_local")
  }

  private func startMultipeerStream(session: MCSession, peer: MCPeerID) throws -> String {
    stateLock.lock()
    if let existingId = peerToChannelId[peer.displayName],
       let existingChannel = activeChannels[existingId],
       !existingChannel.closed {
      stateLock.unlock()
      return existingId
    }
    stateLock.unlock()

    let channelId = "mc-\(UUID().uuidString.lowercased())"
    let outStream = try session.startStream(withName: channelId, toPeer: peer)
    let channel = P2pStreamChannel(channelId: channelId, peer: peer)
    outStream.open()

    stateLock.lock()
    channel.outputStream = outStream
    activeChannels[channelId] = channel
    peerToChannelId[peer.displayName] = channelId
    stateLock.unlock()
    return channelId
  }

  private func closeP2pChannelInternal(channelId: String, reason: String?) {
    stateLock.lock()
    guard let channel = activeChannels.removeValue(forKey: channelId), !channel.closed else {
      stateLock.unlock()
      return
    }
    channel.closed = true
    let outStream = channel.outputStream
    let inStream = channel.inputStream
    channel.outputStream = nil
    channel.inputStream = nil
    peerToChannelId.removeValue(forKey: channel.peer.displayName)
    stateLock.unlock()

    outStream?.close()
    inStream?.close()
    onP2pChannelClosed(channelId, reason)
  }

  // MARK: - MCNearbyServiceAdvertiserDelegate

  func advertiser(
    _ advertiser: MCNearbyServiceAdvertiser,
    didReceiveInvitationFromPeer peerID: MCPeerID,
    withContext context: Data?,
    invitationHandler: @escaping (Bool, MCSession?) -> Void
  ) {
    invitationHandler(true, mcSession)
  }

  // MARK: - MCNearbyServiceBrowserDelegate

  func browser(
    _ browser: MCNearbyServiceBrowser,
    foundPeer peerID: MCPeerID,
    withDiscoveryInfo info: [String: String]?
  ) {
    let nonce = (info?["nonce"] ?? "").lowercased()
    stateLock.lock()
    let localNonce = localNonceHex
    stateLock.unlock()
    if !nonce.isEmpty && nonce == localNonce { return }

    let peerKey = "mc:\(peerID.displayName)"
    stateLock.lock()
    discoveredMcPeers[peerKey] = peerID
    stateLock.unlock()

    let roleStr = (info?["role"] ?? "send").lowercased()
    let role: TransportRole = (roleStr == "recv" || roleStr == "receive") ? .receive : .send

    onPeerDiscovered(
      DiscoveredPeer(
        peerId: peerKey,
        displayName: peerID.displayName,
        os: .ios,
        role: role,
        capabilitiesMask: BurnProtocolConstants.capMultipeer | BurnProtocolConstants.capHotspot,
        sessionId: info?["sid"],
        sessionNonceHex: nonce,
        transportHint: .multipeer,
        rssi: nil,
        distanceMeters: nil,
        lanHost: nil,
        lanPort: nil
      )
    )
  }

  func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
    let peerKey = "mc:\(peerID.displayName)"
    stateLock.lock()
    discoveredMcPeers.removeValue(forKey: peerKey)
    stateLock.unlock()
    onPeerLost(peerKey)
  }

  // MARK: - MCSessionDelegate

  func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
    switch state {
    case .connected:
      stateLock.lock()
      let pending = pendingOpenCompletions.removeValue(forKey: peerID.displayName)
      stateLock.unlock()
      if let pending = pending {
        do {
          let channelId = try startMultipeerStream(session: session, peer: peerID)
          pending(.success(channelId))
        } catch {
          pending(.failure(PigeonError(code: "P2P_STREAM_FAILED", message: error.localizedDescription, details: nil)))
        }
      }
    case .notConnected:
      stateLock.lock()
      let pending = pendingOpenCompletions.removeValue(forKey: peerID.displayName)
      let channelId = peerToChannelId[peerID.displayName]
      stateLock.unlock()

      pending?(.failure(PigeonError(code: "P2P_CONNECT_FAILED", message: "Multipeer peer disconnected", details: nil)))
      if let channelId = channelId {
        closeP2pChannelInternal(channelId: channelId, reason: "peer_disconnected")
      }
    default:
      break
    }
  }

  func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
    stateLock.lock()
    let channelId = peerToChannelId[peerID.displayName]
    stateLock.unlock()
    if let channelId = channelId {
      onP2pChannelData(channelId, data)
    }
  }

  func session(
    _ session: MCSession,
    didReceive stream: InputStream,
    withName streamName: String,
    fromPeer peerID: MCPeerID
  ) {
    var shouldNotifyOpened = false
    stateLock.lock()
    let channelId = peerToChannelId[peerID.displayName] ?? streamName
    let channel: P2pStreamChannel
    if let existing = activeChannels[channelId], !existing.closed {
      channel = existing
    } else {
      channel = P2pStreamChannel(channelId: channelId, peer: peerID)
      activeChannels[channelId] = channel
      peerToChannelId[peerID.displayName] = channelId
      shouldNotifyOpened = true
    }
    channel.inputStream = stream
    stateLock.unlock()

    if shouldNotifyOpened {
      // Open return output stream so both directions can write on the same channelId.
      if let out = try? session.startStream(withName: "\(channelId)-rev", toPeer: peerID) {
        out.open()
        stateLock.lock()
        if !channel.closed {
          channel.outputStream = out
        } else {
          out.close()
        }
        stateLock.unlock()
      }
      onP2pChannelOpened(channelId, "mc:\(peerID.displayName)")
    }

    readQueue.async { [weak self] in
      stream.open()
      var buf = [UInt8](repeating: 0, count: 32_768)
      while true {
        guard let self = self else {
          stream.close()
          break
        }
        self.stateLock.lock()
        let closedNow = channel.closed
        self.stateLock.unlock()
        if closedNow { break }

        let count = stream.read(&buf, maxLength: buf.count)
        if count > 0 {
          self.onP2pChannelData(channelId, Data(buf[0..<count]))
        } else if count == 0 {
          self.closeP2pChannelInternal(channelId: channelId, reason: "eof")
          break
        } else {
          self.closeP2pChannelInternal(
            channelId: channelId,
            reason: stream.streamError?.localizedDescription ?? "stream_error"
          )
          break
        }
      }
    }
  }

  func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
  func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}

  // MARK: - NEHotspotConfigurationManager (iOS <-> Android Off-Grid)

  func joinHotspot(ssid: String, passphrase: String, completion: @escaping (Result<Bool, Error>) -> Void) {
    let config = NEHotspotConfiguration(ssid: ssid, passphrase: passphrase, isWEP: false)
    config.joinOnce = true

    NEHotspotConfigurationManager.shared.apply(config) { [weak self] error in
      if let nsErr = error as NSError? {
        if nsErr.domain == NEHotspotConfigurationErrorDomain &&
           nsErr.code == NEHotspotConfigurationError.alreadyAssociated.rawValue {
          self?.onLinkStateChanged("hotspot_joined", ssid)
          completion(.success(true))
          return
        }
        self?.onError("HOTSPOT_JOIN_FAILED", nsErr.localizedDescription)
        completion(.success(false))
      } else {
        self?.onLinkStateChanged("hotspot_joined", ssid)
        completion(.success(true))
      }
    }
  }

  func leaveHotspot(ssid: String, completion: @escaping (Result<Void, Error>) -> Void) {
    NEHotspotConfigurationManager.shared.removeConfiguration(forSSID: ssid)
    onLinkStateChanged("hotspot_left", ssid)
    completion(.success(()))
  }

  // MARK: - Local IPv4 Interface Inspection

  func getLocalIpv4Address() -> String? {
    var ifaddr: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
    defer { freeifaddrs(ifaddr) }

    var fallbackIp: String?
    var ptr: UnsafeMutablePointer<ifaddrs>? = first
    while let current = ptr {
      let flags = Int32(current.pointee.ifa_flags)
      let isUp = (flags & IFF_UP) != 0
      let isLoopback = (flags & IFF_LOOPBACK) != 0
      if isUp && !isLoopback, let sa = current.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) {
        var hostBuf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        if getnameinfo(
          sa,
          socklen_t(sa.pointee.sa_len),
          &hostBuf,
          socklen_t(hostBuf.count),
          nil,
          0,
          NI_NUMERICHOST
        ) == 0 {
          let ip = String(cString: hostBuf)
          let iface = String(cString: current.pointee.ifa_name)
          if iface == "en0" {
            return ip
          }
          if !iface.hasPrefix("pdp_ip") && fallbackIp == nil {
            fallbackIp = ip
          }
        }
      }
      ptr = current.pointee.ifa_next
    }
    return fallbackIp
  }

  func dispose() {
    stopDiscovery()
    stateLock.lock()
    let ids = Array(activeChannels.keys)
    stateLock.unlock()
    for channelId in ids {
      closeP2pChannelInternal(channelId: channelId, reason: "disposed")
    }
    mcSession?.disconnect()
    mcSession = nil
  }
}
