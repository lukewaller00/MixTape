import Flutter
import Foundation
import UIKit

/// Main Flutter iOS plugin entrypoint implementing Pigeon `TransportHostApi` and
/// forwarding native radio/P2P events to Dart via `TransportFlutterApi` on the main queue.
public final class BurnTransportPlugin: NSObject, FlutterPlugin, TransportHostApi {
  private let flutterApi: TransportFlutterApi
  private let proximity: BurnProximityManager
  private let ble: BurnBleManager
  private let network: BurnIosNetworkManager
  private var backgroundTaskId: UIBackgroundTaskIdentifier = .invalid

  public static func register(with registrar: FlutterPluginRegistrar) {
    let instance = BurnTransportPlugin(messenger: registrar.messenger())
    TransportHostApiSetup.setUp(binaryMessenger: registrar.messenger(), api: instance)
  }

  init(messenger: FlutterBinaryMessenger) {
    let api = TransportFlutterApi(binaryMessenger: messenger)
    self.flutterApi = api

    let dispatchMain: (@escaping () -> Void) -> Void = { block in
      if Thread.isMainThread {
        block()
      } else {
        DispatchQueue.main.async(execute: block)
      }
    }

    let prox = BurnProximityManager(
      onLockOn: { peerId, tier, dist in
        dispatchMain {
          api.onProximityLockOn(peerId: peerId, triggerTier: tier, distanceMeters: dist) { _ in }
        }
      },
      onUwbLocalConfigReady: { peerId, data in
        dispatchMain {
          api.onUwbLocalConfigReady(peerId: peerId, localConfigBytes: FlutterStandardTypedData(bytes: data)) { _ in }
        }
      }
    )
    self.proximity = prox

    self.ble = BurnBleManager(
      proximity: prox,
      onPeerDiscovered: { peer in
        dispatchMain {
          api.onPeerDiscovered(peer: peer) { _ in }
        }
      },
      onPeerLost: { peerId in
        dispatchMain {
          api.onPeerLost(peerId: peerId) { _ in }
        }
      },
      onBleControlMessage: { peerId, channel, data in
        dispatchMain {
          api.onBleControlMessage(
            peerId: peerId,
            channel: channel,
            payload: FlutterStandardTypedData(bytes: data)
          ) { _ in }
        }
      },
      onError: { code, message in
        dispatchMain {
          api.onNativeError(code: code, message: message) { _ in }
        }
      }
    )

    self.network = BurnIosNetworkManager(
      onPeerDiscovered: { peer in
        dispatchMain {
          api.onPeerDiscovered(peer: peer) { _ in }
        }
      },
      onPeerLost: { peerId in
        dispatchMain {
          api.onPeerLost(peerId: peerId) { _ in }
        }
      },
      onP2pChannelOpened: { channelId, peerId in
        dispatchMain {
          api.onP2pChannelOpened(channelId: channelId, peerId: peerId) { _ in }
        }
      },
      onP2pChannelData: { channelId, data in
        dispatchMain {
          api.onP2pChannelData(channelId: channelId, data: FlutterStandardTypedData(bytes: data)) { _ in }
        }
      },
      onP2pChannelClosed: { channelId, reason in
        dispatchMain {
          api.onP2pChannelClosed(channelId: channelId, reason: reason) { _ in }
        }
      },
      onLinkStateChanged: { state, detail in
        dispatchMain {
          api.onLinkStateChanged(state: state, detail: detail) { _ in }
        }
      },
      onError: { code, message in
        dispatchMain {
          api.onNativeError(code: code, message: message) { _ in }
        }
      }
    )

    super.init()
  }

  // MARK: - TransportHostApi

  func getCapabilities(completion: @escaping (Result<NativeCapabilities, Error>) -> Void) {
    let hasUwb = proximity.isUwbSupported
    let hasWifiAware = network.isWifiAwareSupported
    var mask: Int64 = BurnProtocolConstants.capMultipeer | BurnProtocolConstants.capHotspot
    if hasUwb { mask |= BurnProtocolConstants.capUwb }
    if hasWifiAware { mask |= BurnProtocolConstants.capWifiAware }

    let caps = NativeCapabilities(
      os: .ios,
      deviceName: UIDevice.current.name,
      hasBle: true,
      hasBleAdvertising: true,
      hasUwb: hasUwb,
      hasWifiDirect: false,
      hasLocalOnlyHotspot: false,
      hasWifiAware: hasWifiAware,
      hasMultipeer: true,
      hasNearbyConnections: false,
      capabilitiesMask: mask,
      bluetoothGranted: ble.isAuthorized,
      uwbGranted: hasUwb,
      nearbyWifiGranted: true,
      locationGranted: true,
      notificationsGranted: true
    )
    completion(.success(caps))
  }

  func requestPermissions(completion: @escaping (Result<PermissionStatusResult, Error>) -> Void) {
    // On iOS, Bluetooth / Local Network / NearbyInteraction prompts appear lazily on first use.
    let btOk = ble.isAuthorized
    let res = PermissionStatusResult(
      bluetoothGranted: btOk,
      uwbGranted: proximity.isUwbSupported,
      nearbyWifiGranted: true,
      locationGranted: true,
      notificationsGranted: true,
      permanentlyDenied: false,
      rationale: btOk ? nil : "Allow Bluetooth and Local Network access when prompted to burn albums head-to-head."
    )
    completion(.success(res))
  }

  func startDiscovery(config: DiscoveryConfig, completion: @escaping (Result<Void, Error>) -> Void) {
    proximity.startMotionMonitoring()
    if config.enableBle {
      ble.start(config: config)
    }
    network.startDiscovery(config: config)
    DispatchQueue.main.async { [weak self] in
      self?.flutterApi.onLinkStateChanged(state: "discovering", detail: config.role == .send ? "send" : "receive") { _ in }
    }
    completion(.success(()))
  }

  func stopDiscovery(completion: @escaping (Result<Void, Error>) -> Void) {
    ble.stop()
    network.stopDiscovery()
    proximity.stopUwbRanging()
    proximity.stopMotionMonitoring()
    DispatchQueue.main.async { [weak self] in
      self?.flutterApi.onLinkStateChanged(state: "idle", detail: nil) { _ in }
    }
    completion(.success(()))
  }

  func connectBlePeer(peerId: String, completion: @escaping (Result<Void, Error>) -> Void) {
    ble.connectPeer(peerId, completion: mainCompletion(completion))
  }

  func sendBleControlMessage(
    peerId: String,
    channel: String,
    payload: FlutterStandardTypedData,
    completion: @escaping (Result<Void, Error>) -> Void
  ) {
    ble.sendMessage(
      peerId: peerId,
      channel: channel,
      payload: payload.data,
      completion: mainCompletion(completion)
    )
  }

  func disconnectBlePeer(peerId: String, completion: @escaping (Result<Void, Error>) -> Void) {
    ble.disconnectPeer(peerId)
    completion(.success(()))
  }

  func startUwbRanging(
    peerId: String,
    peerConfigBytes: FlutterStandardTypedData,
    completion: @escaping (Result<Void, Error>) -> Void
  ) {
    proximity.startUwbRanging(peerId: peerId, peerConfigBytes: peerConfigBytes.data)
    completion(.success(()))
  }

  func stopUwbRanging(completion: @escaping (Result<Void, Error>) -> Void) {
    proximity.stopUwbRanging()
    completion(.success(()))
  }

  func startLocalHotspot(completion: @escaping (Result<HotspotCredentials, Error>) -> Void) {
    // iOS cannot programmatically create a LocalOnlyHotspot; Android hosts while iOS joins via NEHotspotConfigurationManager.
    completion(
      .failure(
        PigeonError(
          code: "UNSUPPORTED_ON_IOS",
          message: "iOS cannot programmatically host a LocalOnlyHotspot; let the Android peer host and join via joinHotspot.",
          details: nil
        )
      )
    )
  }

  func stopLocalHotspot(completion: @escaping (Result<Void, Error>) -> Void) {
    completion(.success(()))
  }

  func joinHotspot(
    ssid: String,
    passphrase: String,
    completion: @escaping (Result<Bool, Error>) -> Void
  ) {
    network.joinHotspot(ssid: ssid, passphrase: passphrase, completion: mainCompletion(completion))
  }

  func leaveHotspot(ssid: String, completion: @escaping (Result<Void, Error>) -> Void) {
    network.leaveHotspot(ssid: ssid, completion: mainCompletion(completion))
  }

  func openP2pChannel(peerId: String, completion: @escaping (Result<String, Error>) -> Void) {
    network.openP2pChannel(peerId: peerId, completion: mainCompletion(completion))
  }

  func writeP2pChannel(
    channelId: String,
    data: FlutterStandardTypedData,
    completion: @escaping (Result<Void, Error>) -> Void
  ) {
    network.writeP2pChannel(channelId: channelId, data: data.data, completion: mainCompletion(completion))
  }

  func closeP2pChannel(channelId: String, completion: @escaping (Result<Void, Error>) -> Void) {
    network.closeP2pChannel(channelId: channelId)
    completion(.success(()))
  }

  func startForegroundTransferService(
    title: String,
    subtitle: String,
    progress: Int64,
    completion: @escaping (Result<Void, Error>) -> Void
  ) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.endBackgroundTaskIfNeeded()
      self.backgroundTaskId = UIApplication.shared.beginBackgroundTask(withName: "BurnDropTransfer") { [weak self] in
        self?.endBackgroundTaskIfNeeded()
      }
      completion(.success(()))
    }
  }

  func updateForegroundTransferProgress(
    subtitle: String,
    progress: Int64,
    completion: @escaping (Result<Void, Error>) -> Void
  ) {
    completion(.success(()))
  }

  func stopForegroundTransferService(completion: @escaping (Result<Void, Error>) -> Void) {
    DispatchQueue.main.async { [weak self] in
      self?.endBackgroundTaskIfNeeded()
      completion(.success(()))
    }
  }

  func getLocalIpAddress(completion: @escaping (Result<String?, Error>) -> Void) {
    completion(.success(network.getLocalIpv4Address()))
  }

  func getAvailableStorageBytes(path: String, completion: @escaping (Result<Int64, Error>) -> Void) {
    var url = URL(fileURLWithPath: path)
    while !FileManager.default.fileExists(atPath: url.path) && url.path != "/" {
      url.deleteLastPathComponent()
    }
    do {
      let values = try url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
      if let important = values.volumeAvailableCapacityForImportantUsage {
        completion(.success(important))
      } else if let cap = values.volumeAvailableCapacity {
        completion(.success(Int64(cap)))
      } else {
        completion(.success(-1))
      }
    } catch {
      completion(.success(-1))
    }
  }

  func analyzeAudioFile(
    filePath: String,
    bucketCount: Int64,
    completion: @escaping (Result<AudioAnalysisResult, Error>) -> Void
  ) {
    let reply = mainCompletion(completion)
    DispatchQueue.global(qos: .userInitiated).async {
      do {
        let res = try BurnAudioStudioProcessor.analyzeAudioFile(
          filePath: filePath,
          bucketCount: Int(bucketCount)
        )
        reply(.success(res))
      } catch {
        reply(.failure(PigeonError(code: "AUDIO_ANALYZE_FAILED", message: error.localizedDescription, details: nil)))
      }
    }
  }

  func renderAudioSegment(
    request: AudioRenderSegmentRequest,
    completion: @escaping (Result<AudioRenderResult, Error>) -> Void
  ) {
    let reply = mainCompletion(completion)
    DispatchQueue.global(qos: .userInitiated).async {
      do {
        let res = try BurnAudioStudioProcessor.renderAudioSegment(request: request)
        reply(.success(res))
      } catch {
        reply(.failure(PigeonError(code: "AUDIO_RENDER_FAILED", message: error.localizedDescription, details: nil)))
      }
    }
  }

  func consumePendingSharedFiles(completion: @escaping (Result<[String], Error>) -> Void) {
    completion(.success([]))
  }

  private func mainCompletion<T>(
    _ completion: @escaping (Result<T, Error>) -> Void
  ) -> (Result<T, Error>) -> Void {
    let lock = NSLock()
    var replied = false
    return { result in
      lock.lock()
      let alreadyReplied = replied
      replied = true
      lock.unlock()
      if alreadyReplied { return }

      if Thread.isMainThread {
        completion(result)
      } else {
        DispatchQueue.main.async {
          completion(result)
        }
      }
    }
  }

  private func endBackgroundTaskIfNeeded() {
    if backgroundTaskId != .invalid {
      UIApplication.shared.endBackgroundTask(backgroundTaskId)
      backgroundTaskId = .invalid
    }
  }
}
