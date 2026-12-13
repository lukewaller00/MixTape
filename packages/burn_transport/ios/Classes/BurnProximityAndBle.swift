import CoreBluetooth
import CoreMotion
import Foundation
import NearbyInteraction

/// iOS Tier 1 (NearbyInteraction UWB for iOS <-> iOS) and Tier 2 (filtered BLE RSSI
/// moving average + CoreMotion tap impulse corroboration) proximity detector.
final class BurnProximityManager: NSObject, NISessionDelegate {
  private struct RssiTracker {
    var samples: [Int] = []
    var sustainStart: Date?
    var bumpSustainStart: Date?
    var lastLockOn: Date = .distantPast
  }

  private let lock = NSLock()
  private let motionManager = CMMotionManager()
  private let motionQueue: OperationQueue = {
    let q = OperationQueue()
    q.name = "com.burndrop.motion"
    q.maxConcurrentOperationCount = 1
    return q
  }()

  private var rssiTrackers: [String: RssiTracker] = [:]
  private var lastBumpAt: Date = .distantPast
  private let bumpAccelThresholdG = 0.45

  private var niSession: NISession?
  private var activeUwbPeerId: String?
  private var uwbSustainStart: Date?
  private var prevUwbDistance: Double?
  private var lastUwbLockOn: Date = .distantPast

  private let onLockOn: (String, String, Double?) -> Void
  private let onUwbLocalConfigReady: (String, Data) -> Void

  init(
    onLockOn: @escaping (String, String, Double?) -> Void,
    onUwbLocalConfigReady: @escaping (String, Data) -> Void
  ) {
    self.onLockOn = onLockOn
    self.onUwbLocalConfigReady = onUwbLocalConfigReady
    super.init()
  }

  var isUwbSupported: Bool {
    if #available(iOS 16.0, *) {
      return NISession.deviceCapabilities.supportsPreciseDistanceMeasurement
    } else {
      return NISession.isSupported
    }
  }

  func startMotionMonitoring() {
    guard motionManager.isDeviceMotionAvailable, !motionManager.isDeviceMotionActive else {
      return
    }
    motionManager.deviceMotionUpdateInterval = 1.0 / 50.0
    motionManager.startDeviceMotionUpdates(to: motionQueue) { [weak self] motion, _ in
      guard let self = self, let ua = motion?.userAcceleration else { return }
      let mag = sqrt(ua.x * ua.x + ua.y * ua.y + ua.z * ua.z)
      if mag >= self.bumpAccelThresholdG {
        self.lock.lock()
        self.lastBumpAt = Date()
        self.lock.unlock()
      }
    }
  }

  func stopMotionMonitoring() {
    if motionManager.isDeviceMotionActive {
      motionManager.stopDeviceMotionUpdates()
    }
    lock.lock()
    rssiTrackers.removeAll()
    lastBumpAt = .distantPast
    lock.unlock()
  }

  func recordBleRssi(peerId: String, rssi: Int) {
    guard rssi < 0 && rssi > -120 else { return }
    let now = Date()

    lock.lock()
    var tracker = rssiTrackers[peerId] ?? RssiTracker()
    tracker.samples.append(rssi)
    if tracker.samples.count > 5 {
      tracker.samples.removeFirst()
    }
    let avg = Double(tracker.samples.reduce(0, +)) / Double(tracker.samples.count)
    let recentBump = now.timeIntervalSince(lastBumpAt) <= BurnProtocolConstants.bumpCorrelationWindowSec

    var triggered = false
    if now.timeIntervalSince(tracker.lastLockOn) >= BurnProtocolConstants.lockOnCooldownSec {
      if avg >= BurnProtocolConstants.rssiLockThresholdDbm {
        if let start = tracker.sustainStart {
          if now.timeIntervalSince(start) >= BurnProtocolConstants.rssiLockSustainSec {
            tracker.lastLockOn = now
            tracker.sustainStart = nil
            tracker.bumpSustainStart = nil
            triggered = true
          }
        } else {
          tracker.sustainStart = now
        }
      } else {
        tracker.sustainStart = nil
      }

      if !triggered && avg >= BurnProtocolConstants.rssiBumpThresholdDbm && recentBump {
        if let start = tracker.bumpSustainStart {
          if now.timeIntervalSince(start) >= BurnProtocolConstants.rssiBumpSustainSec {
            tracker.lastLockOn = now
            tracker.sustainStart = nil
            tracker.bumpSustainStart = nil
            triggered = true
          }
        } else {
          tracker.bumpSustainStart = now
        }
      } else if avg < BurnProtocolConstants.rssiBumpThresholdDbm {
        tracker.bumpSustainStart = nil
      }
    }

    rssiTrackers[peerId] = tracker
    lock.unlock()

    if triggered {
      onLockOn(peerId, "ble_rssi_tap", estimateDistance(avgRssi: avg))
    }
  }

  func clearPeer(_ peerId: String) {
    lock.lock()
    rssiTrackers.removeValue(forKey: peerId)
    lock.unlock()
  }

  /// Starts `NINearbyPeerConfiguration` UWB ranging (iOS <-> iOS).
  /// Passing empty `peerConfigBytes` creates an `NISession` and emits the archived
  /// local `NIDiscoveryToken` via `onUwbLocalConfigReady`. Passing a peer's archived
  /// token starts active ranging. Silently degrades to Tier 2 on unsupported hardware
  /// or cross-OS blobs.
  func startUwbRanging(peerId: String, peerConfigBytes: Data) {
    guard isUwbSupported else { return }

    if niSession == nil || activeUwbPeerId != peerId {
      stopUwbRanging()
      let session = NISession()
      session.delegate = self
      niSession = session
      activeUwbPeerId = peerId

      if let token = session.discoveryToken,
         let tokenData = try? NSKeyedArchiver.archivedData(
           withRootObject: token,
           requiringSecureCoding: true
         ) {
        onUwbLocalConfigReady(peerId, tokenData)
      }
    }

    guard !peerConfigBytes.isEmpty, let session = niSession else { return }

    // Try iOS <-> iOS NIDiscoveryToken first; cross-OS accessory tokens are post-v1 and fall back silently.
    if let peerToken = try? NSKeyedUnarchiver.unarchivedObject(
      ofClass: NIDiscoveryToken.self,
      from: peerConfigBytes
    ) {
      let config = NINearbyPeerConfiguration(peerToken: peerToken)
      session.run(config)
    } else if #available(iOS 15.0, *),
              let accessoryConfig = try? NINearbyAccessoryConfiguration(data: peerConfigBytes) {
      // Experimental cross-OS hook: runs only if peer supplies a valid NI Accessory config blob.
      session.run(accessoryConfig)
    }
  }

  func stopUwbRanging() {
    niSession?.invalidate()
    niSession = nil
    activeUwbPeerId = nil
    uwbSustainStart = nil
    prevUwbDistance = nil
  }

  // MARK: - NISessionDelegate

  func session(_ session: NISession, didUpdate nearbyObjects: [NINearbyObject]) {
    guard let peerId = activeUwbPeerId,
          let distFloat = nearbyObjects.first?.distance else {
      return
    }
    let dist = Double(distFloat)
    let now = Date()

    if now.timeIntervalSince(lastUwbLockOn) < BurnProtocolConstants.lockOnCooldownSec {
      prevUwbDistance = dist
      return
    }

    let closingFast: Bool
    if let prev = prevUwbDistance {
      closingFast = (prev - dist) > 0.04 && dist < BurnProtocolConstants.uwbClosingDistanceMeters
    } else {
      closingFast = false
    }
    prevUwbDistance = dist

    if dist <= BurnProtocolConstants.uwbLockDistanceMeters {
      if let start = uwbSustainStart {
        if now.timeIntervalSince(start) >= BurnProtocolConstants.uwbLockSustainSec {
          lastUwbLockOn = now
          uwbSustainStart = nil
          onLockOn(peerId, "uwb", dist)
        }
      } else {
        uwbSustainStart = now
      }
    } else if closingFast {
      if let start = uwbSustainStart {
        if now.timeIntervalSince(start) >= 0.20 {
          lastUwbLockOn = now
          uwbSustainStart = nil
          onLockOn(peerId, "uwb", dist)
        }
      } else {
        uwbSustainStart = now
      }
    } else {
      uwbSustainStart = nil
    }
  }

  func session(_ session: NISession, didInvalidateWithError error: Error) {
    // Degrade silently to Tier 2 BLE RSSI + motion fallback.
    niSession = nil
    activeUwbPeerId = nil
  }

  private func estimateDistance(avgRssi: Double) -> Double {
    let ratio = (-59.0 - avgRssi) / 22.0
    return min(max(pow(10.0, ratio), 0.05), 10.0)
  }
}

/// CoreBluetooth peripheral + central implementing locked BurnDrop GATT UUIDs,
/// iOS-safe advertising (`ServiceUUIDs` + `BD-xxxx` LocalName), `INFO` characteristic,
/// and 2-byte BLE control fragmentation/reassembly.
final class BurnBleManager: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate, CBPeripheralManagerDelegate {
  private struct CentralPeerState {
    let peripheral: CBPeripheral
    var displayName: String
    var os: TransportOs = .unknown
    var role: TransportRole = .receive
    var capabilitiesMask: Int64 = 0
    var sessionNonceHex: String = ""
    var lastRssi: Int = -90
    var infoChar: CBCharacteristic?
    var handshakeChar: CBCharacteristic?
    var controlChar: CBCharacteristic?
    var ready: Bool = false
    var connectCompletion: ((Result<Void, Error>) -> Void)?
  }

  private struct PendingNotifyItem {
    let central: CBCentral
    let characteristic: CBMutableCharacteristic
    let fragment: Data
  }

  private let bleQueue = DispatchQueue(label: "com.burndrop.ble")
  private let serviceUUID = CBUUID(string: BurnProtocolConstants.serviceUUIDString)
  private let infoUUID = CBUUID(string: BurnProtocolConstants.charInfoUUIDString)
  private let handshakeUUID = CBUUID(string: BurnProtocolConstants.charHandshakeUUIDString)
  private let controlUUID = CBUUID(string: BurnProtocolConstants.charControlUUIDString)
  private let uwbConfigUUID = CBUUID(string: BurnProtocolConstants.charUwbConfigUUIDString)

  private var centralManager: CBCentralManager?
  private var peripheralManager: CBPeripheralManager?
  private var activeConfig: DiscoveryConfig?
  private var localInfoBytes = Data()

  private var peripheralHandshakeChar: CBMutableCharacteristic?
  private var peripheralControlChar: CBMutableCharacteristic?
  private var subscribedCentrals: [String: CBCentral] = [:]
  private var pendingNotifyQueue: [PendingNotifyItem] = []
  private var centralPeers: [String: CentralPeerState] = [:]
  private var reassemblers: [String: BurnBleReassembler] = [:]
  private var serviceAdded = false

  private let proximity: BurnProximityManager
  private let onPeerDiscovered: (DiscoveredPeer) -> Void
  private let onPeerLost: (String) -> Void
  private let onBleControlMessage: (String, String, Data) -> Void
  private let onError: (String, String) -> Void

  init(
    proximity: BurnProximityManager,
    onPeerDiscovered: @escaping (DiscoveredPeer) -> Void,
    onPeerLost: @escaping (String) -> Void,
    onBleControlMessage: @escaping (String, String, Data) -> Void,
    onError: @escaping (String, String) -> Void
  ) {
    self.proximity = proximity
    self.onPeerDiscovered = onPeerDiscovered
    self.onPeerLost = onPeerLost
    self.onBleControlMessage = onBleControlMessage
    self.onError = onError
    super.init()
  }

  var isAuthorized: Bool {
    if #available(iOS 13.1, *) {
      return CBCentralManager.authorization == .allowedAlways
    }
    return true
  }

  func start(config: DiscoveryConfig) {
    bleQueue.async { [weak self] in
      guard let self = self else { return }
      self.activeConfig = config
      self.localInfoBytes = BurnProtocolConstants.encodeInfoPayload(
        role: config.role,
        capabilitiesMask: config.capabilitiesMask,
        sessionNonceHex: config.sessionNonceHex,
        deviceLabel: config.deviceName
      )

      if self.centralManager == nil {
        self.centralManager = CBCentralManager(delegate: self, queue: self.bleQueue)
      } else if self.centralManager?.state == .poweredOn {
        self.beginScanning()
      }

      if self.peripheralManager == nil {
        self.peripheralManager = CBPeripheralManager(delegate: self, queue: self.bleQueue)
      } else if self.peripheralManager?.state == .poweredOn {
        self.setupPeripheralServiceAndAdvertise()
      }
    }
  }

  func stop() {
    bleQueue.async { [weak self] in
      guard let self = self else { return }
      self.activeConfig = nil
      self.centralManager?.stopScan()
      for (_, state) in self.centralPeers {
        state.connectCompletion?(.failure(PigeonError(code: "BLE_STOPPED", message: "Discovery stopped", details: nil)))
        self.centralManager?.cancelPeripheralConnection(state.peripheral)
      }
      self.centralPeers.removeAll()
      self.peripheralManager?.stopAdvertising()
      self.subscribedCentrals.removeAll()
      self.pendingNotifyQueue.removeAll()
      self.reassemblers.removeAll()
    }
  }

  func connectPeer(_ peerId: String, completion: @escaping (Result<Void, Error>) -> Void) {
    bleQueue.async { [weak self] in
      guard let self = self else { return }
      if self.subscribedCentrals[peerId] != nil {
        completion(.success(()))
        return
      }
      guard var state = self.centralPeers[peerId] else {
        completion(.failure(PigeonError(code: "PEER_NOT_FOUND", message: "Unknown BLE peer \(peerId)", details: nil)))
        return
      }
      if state.ready {
        completion(.success(()))
        return
      }
      state.connectCompletion = completion
      self.centralPeers[peerId] = state
      self.centralManager?.connect(state.peripheral, options: nil)
    }
  }

  func disconnectPeer(_ peerId: String) {
    bleQueue.async { [weak self] in
      guard let self = self else { return }
      if let state = self.centralPeers.removeValue(forKey: peerId) {
        self.centralManager?.cancelPeripheralConnection(state.peripheral)
      }
      self.subscribedCentrals.removeValue(forKey: peerId)
      self.pendingNotifyQueue.removeAll { $0.central.identifier.uuidString == peerId }
      self.reassemblers.removeValue(forKey: "\(peerId):handshake")
      self.reassemblers.removeValue(forKey: "\(peerId):control")
    }
  }

  func sendMessage(
    peerId: String,
    channel: String,
    payload: Data,
    completion: @escaping (Result<Void, Error>) -> Void
  ) {
    bleQueue.async { [weak self] in
      guard let self = self else { return }
      guard payload.count <= BurnProtocolConstants.maxReassembledBleMessage else {
        completion(.failure(PigeonError(code: "PAYLOAD_TOO_LARGE", message: "BLE message exceeds 4096 bytes", details: nil)))
        return
      }
      let isHandshake = channel.lowercased() == "handshake"
      let isControl = channel.lowercased() == "control"
      guard isHandshake || isControl else {
        completion(.failure(PigeonError(code: "INVALID_CHANNEL", message: "Unknown BLE channel \(channel)", details: nil)))
        return
      }

      if let state = self.centralPeers[peerId], state.ready {
        guard let char = isHandshake ? state.handshakeChar : state.controlChar else {
          completion(.failure(PigeonError(code: "CHAR_MISSING", message: "GATT characteristic missing", details: nil)))
          return
        }
        let maxWrite = state.peripheral.maximumWriteValueLength(for: .withResponse)
        let fragments = BurnProtocolConstants.fragmentBleMessage(payload, maxAttPayloadBytes: maxWrite)
        for frag in fragments {
          state.peripheral.writeValue(frag, for: char, type: .withResponse)
        }
        completion(.success(()))
        return
      }

      if let central = self.subscribedCentrals[peerId],
         let char = isHandshake ? self.peripheralHandshakeChar : self.peripheralControlChar {
        let maxNotify = central.maximumUpdateValueLength
        let fragments = BurnProtocolConstants.fragmentBleMessage(payload, maxAttPayloadBytes: maxNotify)
        for frag in fragments {
          self.pendingNotifyQueue.append(
            PendingNotifyItem(central: central, characteristic: char, fragment: frag)
          )
        }
        self.drainPeripheralNotifications()
        completion(.success(()))
        return
      }

      completion(.failure(PigeonError(code: "NOT_CONNECTED", message: "BLE peer \(peerId) not connected", details: nil)))
    }
  }

  private func beginScanning() {
    guard activeConfig != nil else { return }
    centralManager?.scanForPeripherals(
      withServices: [serviceUUID],
      options: [CBCentralManagerScanOptionAllowDuplicatesKey: true]
    )
  }

  private func setupPeripheralServiceAndAdvertise() {
    guard let pm = peripheralManager, let config = activeConfig else { return }
    if !serviceAdded {
      let infoChar = CBMutableCharacteristic(
        type: infoUUID,
        properties: [.read],
        value: nil,
        permissions: [.readable]
      )
      let handshakeChar = CBMutableCharacteristic(
        type: handshakeUUID,
        properties: [.write, .writeWithoutResponse, .notify],
        value: nil,
        permissions: [.writeable]
      )
      let controlChar = CBMutableCharacteristic(
        type: controlUUID,
        properties: [.write, .writeWithoutResponse, .notify],
        value: nil,
        permissions: [.writeable]
      )
      let uwbChar = CBMutableCharacteristic(
        type: uwbConfigUUID,
        properties: [.read, .write, .notify],
        value: nil,
        permissions: [.readable, .writeable]
      )

      let service = CBMutableService(type: serviceUUID, primary: true)
      service.characteristics = [infoChar, handshakeChar, controlChar, uwbChar]
      peripheralHandshakeChar = handshakeChar
      peripheralControlChar = controlChar
      pm.add(service)
      serviceAdded = true
    }

    let shortName = BurnProtocolConstants.shortLocalName(sessionNonceHex: config.sessionNonceHex)
    pm.startAdvertising([
      CBAdvertisementDataServiceUUIDsKey: [serviceUUID],
      CBAdvertisementDataLocalNameKey: shortName,
    ])
  }

  // MARK: - CBCentralManagerDelegate

  func centralManagerDidUpdateState(_ central: CBCentralManager) {
    switch central.state {
    case .poweredOn:
      if activeConfig != nil {
        beginScanning()
      }
    case .poweredOff:
      onError("BLE_DISABLED", "Bluetooth is powered off on iOS.")
    case .unauthorized:
      onError("PERMISSION_DENIED", "Bluetooth permission denied in iOS Settings.")
    default:
      break
    }
  }

  func centralManager(
    _ central: CBCentralManager,
    didDiscover peripheral: CBPeripheral,
    advertisementData: [String: Any],
    rssi RSSI: NSNumber
  ) {
    let peerId = peripheral.identifier.uuidString
    let rssiInt = RSSI.intValue
    proximity.recordBleRssi(peerId: peerId, rssi: rssiInt)

    let advName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String)
      ?? peripheral.name
      ?? "Nearby BurnDrop"

    if var existing = centralPeers[peerId] {
      existing.lastRssi = rssiInt
      centralPeers[peerId] = existing
      emitPeer(peerId: peerId, state: existing)
      return
    }

    let fallbackRole: TransportRole = (activeConfig?.role == .send) ? .receive : .send
    let state = CentralPeerState(
      peripheral: peripheral,
      displayName: advName,
      role: fallbackRole,
      lastRssi: rssiInt
    )
    centralPeers[peerId] = state
    emitPeer(peerId: peerId, state: state)
  }

  func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
    peripheral.delegate = self
    peripheral.discoverServices([serviceUUID])
  }

  func centralManager(
    _ central: CBCentralManager,
    didFailToConnect peripheral: CBPeripheral,
    error: Error?
  ) {
    let peerId = peripheral.identifier.uuidString
    if var state = centralPeers[peerId] {
      state.connectCompletion?(.failure(PigeonError(code: "BLE_CONNECT_FAILED", message: error?.localizedDescription, details: nil)))
      state.connectCompletion = nil
      centralPeers[peerId] = state
    }
  }

  func centralManager(
    _ central: CBCentralManager,
    didDisconnectPeripheral peripheral: CBPeripheral,
    error: Error?
  ) {
    let peerId = peripheral.identifier.uuidString
    if var state = centralPeers[peerId] {
      state.ready = false
      if let cb = state.connectCompletion {
        state.connectCompletion = nil
        cb(.failure(PigeonError(code: "BLE_DISCONNECTED", message: error?.localizedDescription ?? "Peripheral disconnected", details: nil)))
      }
      centralPeers[peerId] = state
    }
  }

  // MARK: - CBPeripheralDelegate

  func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
    let peerId = peripheral.identifier.uuidString
    if let error = error {
      failPendingConnect(peerId: peerId, code: "BLE_DISCOVERY_FAILED", message: error.localizedDescription)
      return
    }
    guard let service = peripheral.services?.first(where: { $0.uuid == serviceUUID }) else {
      failPendingConnect(peerId: peerId, code: "BLE_SERVICE_MISSING", message: "BurnDrop GATT service not found")
      return
    }
    peripheral.discoverCharacteristics([infoUUID, handshakeUUID, controlUUID, uwbConfigUUID], for: service)
  }

  func peripheral(
    _ peripheral: CBPeripheral,
    didDiscoverCharacteristicsFor service: CBService,
    error: Error?
  ) {
    let peerId = peripheral.identifier.uuidString
    if let error = error {
      failPendingConnect(peerId: peerId, code: "BLE_DISCOVERY_FAILED", message: error.localizedDescription)
      return
    }
    guard var state = centralPeers[peerId] else { return }

    for char in service.characteristics ?? [] {
      switch char.uuid {
      case infoUUID:
        state.infoChar = char
        peripheral.readValue(for: char)
      case handshakeUUID:
        state.handshakeChar = char
        peripheral.setNotifyValue(true, for: char)
      case controlUUID:
        state.controlChar = char
        peripheral.setNotifyValue(true, for: char)
      default:
        break
      }
    }

    guard state.handshakeChar != nil && state.controlChar != nil else {
      failPendingConnect(peerId: peerId, code: "BLE_CHAR_MISSING", message: "BurnDrop GATT characteristics not found")
      return
    }

    state.ready = true
    let cb = state.connectCompletion
    state.connectCompletion = nil
    centralPeers[peerId] = state
    cb?(.success(()))
  }

  private func failPendingConnect(peerId: String, code: String, message: String) {
    guard var state = centralPeers[peerId] else { return }
    state.ready = false
    let cb = state.connectCompletion
    state.connectCompletion = nil
    centralPeers[peerId] = state
    cb?(.failure(PigeonError(code: code, message: message, details: nil)))
  }

  func peripheral(
    _ peripheral: CBPeripheral,
    didUpdateValueFor characteristic: CBCharacteristic,
    error: Error?
  ) {
    guard error == nil, let value = characteristic.value else { return }
    let peerId = peripheral.identifier.uuidString

    if characteristic.uuid == infoUUID {
      if let info = BurnProtocolConstants.decodeInfoPayload(value),
         var state = centralPeers[peerId] {
        state.displayName = info.deviceLabel
        state.os = info.os
        state.role = info.role
        state.capabilitiesMask = info.capabilitiesMask
        state.sessionNonceHex = info.sessionNonceHex
        centralPeers[peerId] = state
        emitPeer(peerId: peerId, state: state)
      }
      return
    }

    handleIncomingFragment(peerId: peerId, uuid: characteristic.uuid, packet: value)
  }

  // MARK: - CBPeripheralManagerDelegate

  func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
    if peripheral.state == .poweredOn, activeConfig != nil {
      setupPeripheralServiceAndAdvertise()
    }
  }

  func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveRead request: CBATTRequest) {
    if request.characteristic.uuid == infoUUID {
      if request.offset <= localInfoBytes.count {
        request.value = localInfoBytes.subdata(in: request.offset..<localInfoBytes.count)
        peripheral.respond(to: request, withResult: .success)
      } else {
        peripheral.respond(to: request, withResult: .invalidOffset)
      }
    } else {
      peripheral.respond(to: request, withResult: .attributeNotFound)
    }
  }

  func peripheralManager(
    _ peripheral: CBPeripheralManager,
    central: CBCentral,
    didSubscribeTo characteristic: CBCharacteristic
  ) {
    subscribedCentrals[central.identifier.uuidString] = central
  }

  func peripheralManager(
    _ peripheral: CBPeripheralManager,
    central: CBCentral,
    didUnsubscribeFrom characteristic: CBCharacteristic
  ) {
    let peerId = central.identifier.uuidString
    subscribedCentrals.removeValue(forKey: peerId)
    pendingNotifyQueue.removeAll { $0.central.identifier.uuidString == peerId }
  }

  func peripheralManagerIsReady(toUpdateSubscribers peripheral: CBPeripheralManager) {
    drainPeripheralNotifications()
  }

  private func drainPeripheralNotifications() {
    guard let pm = peripheralManager else { return }
    while !pendingNotifyQueue.isEmpty {
      let item = pendingNotifyQueue[0]
      let sent = pm.updateValue(
        item.fragment,
        for: item.characteristic,
        onSubscribedCentrals: [item.central]
      )
      if sent {
        pendingNotifyQueue.removeFirst()
      } else {
        // Transmit queue is full; CoreBluetooth will invoke peripheralManagerIsReady(toUpdateSubscribers:).
        return
      }
    }
  }

  func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveWrite requests: [CBATTRequest]) {
    for req in requests {
      let peerId = req.central.identifier.uuidString
      subscribedCentrals[peerId] = req.central
      if let data = req.value {
        handleIncomingFragment(peerId: peerId, uuid: req.characteristic.uuid, packet: data)
      }
      peripheral.respond(to: req, withResult: .success)
    }
  }

  private func handleIncomingFragment(peerId: String, uuid: CBUUID, packet: Data) {
    let channel: String
    if uuid == handshakeUUID {
      channel = "handshake"
    } else if uuid == controlUUID {
      channel = "control"
    } else {
      return
    }

    let key = "\(peerId):\(channel)"
    let reassembler = reassemblers[key] ?? {
      let r = BurnBleReassembler()
      reassemblers[key] = r
      return r
    }()

    switch reassembler.feed(packet) {
    case .incomplete:
      break
    case .complete(let payload):
      onBleControlMessage(peerId, channel, payload)
    case .error(let reason):
      onError("BLE_REASSEMBLY_ERROR", reason)
    }
  }

  private func emitPeer(peerId: String, state: CentralPeerState) {
    onPeerDiscovered(
      DiscoveredPeer(
        peerId: peerId,
        displayName: state.displayName,
        os: state.os,
        role: state.role,
        capabilitiesMask: state.capabilitiesMask,
        sessionId: nil,
        sessionNonceHex: state.sessionNonceHex,
        transportHint: .ble,
        rssi: Int64(state.lastRssi),
        distanceMeters: nil,
        lanHost: nil,
        lanPort: nil
      )
    )
  }
}
