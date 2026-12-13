import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartOut: 'packages/burn_transport/lib/src/transport_api.g.dart',
    dartOptions: DartOptions(),
    dartPackageName: 'burn_transport',
    kotlinOut:
        'packages/burn_transport/android/src/main/kotlin/com/burndrop/burn_transport/TransportApi.g.kt',
    kotlinOptions: KotlinOptions(package: 'com.burndrop.burn_transport'),
    swiftOut: 'packages/burn_transport/ios/Classes/TransportApi.g.swift',
    swiftOptions: SwiftOptions(),
  ),
)
/// Role advertised during proximity & mDNS discovery.
enum TransportRole {
  send,
  receive,
}

/// Peer operating system reported via BLE INFO / mDNS TXT.
enum TransportOs {
  ios,
  android,
  unknown,
}

/// Hint indicating how a peer was discovered or which transport is preferred.
enum TransportHint {
  mdns,
  ble,
  multipeer,
  nearby,
  wifiDirect,
  wifiAware,
  hotspot,
}

/// Hardware & runtime permission capabilities of the local device.
class NativeCapabilities {
  NativeCapabilities({
    required this.os,
    required this.deviceName,
    required this.hasBle,
    required this.hasBleAdvertising,
    required this.hasUwb,
    required this.hasWifiDirect,
    required this.hasLocalOnlyHotspot,
    required this.hasWifiAware,
    required this.hasMultipeer,
    required this.hasNearbyConnections,
    required this.capabilitiesMask,
    required this.bluetoothGranted,
    required this.uwbGranted,
    required this.nearbyWifiGranted,
    required this.locationGranted,
    required this.notificationsGranted,
  });

  TransportOs os;
  String deviceName;
  bool hasBle;
  bool hasBleAdvertising;
  bool hasUwb;
  bool hasWifiDirect;
  bool hasLocalOnlyHotspot;
  bool hasWifiAware;
  bool hasMultipeer;
  bool hasNearbyConnections;

  /// Protocol bitmask (bit 0=UWB, 1=Multipeer, 2=Nearby/WifiP2p, 3=Hotspot, 4=WiFiAware).
  int capabilitiesMask;
  bool bluetoothGranted;
  bool uwbGranted;
  bool nearbyWifiGranted;
  bool locationGranted;
  bool notificationsGranted;
}

/// Result of requesting runtime transport permissions.
class PermissionStatusResult {
  PermissionStatusResult({
    required this.bluetoothGranted,
    required this.uwbGranted,
    required this.nearbyWifiGranted,
    required this.locationGranted,
    required this.notificationsGranted,
    required this.permanentlyDenied,
    this.rationale,
  });

  bool bluetoothGranted;
  bool uwbGranted;
  bool nearbyWifiGranted;
  bool locationGranted;
  bool notificationsGranted;
  bool permanentlyDenied;
  String? rationale;
}

/// Configuration passed to [TransportHostApi.startDiscovery]
/// (`docs/ARCHITECTURE.md` §10).
class DiscoveryConfig {
  DiscoveryConfig({
    required this.role,
    required this.deviceName,
    required this.sessionNonceHex,
    required this.capabilitiesMask,
    required this.tcpPort,
    required this.enableBle,
    required this.enableMdns,
    required this.enableUwb,
    this.sessionId,
  });

  TransportRole role;
  String deviceName;

  /// Optional 32-char lowercase hex session id advertised in `_cdburn._tcp`
  /// mDNS TXT record as `sid=<32-hex>`.
  String? sessionId;

  /// 8-char lowercase hex encoding of the 4-byte ephemeral session_nonce.
  String sessionNonceHex;
  int capabilitiesMask;

  /// Listening Dart TCP port when sender (0 when receiver).
  int tcpPort;
  bool enableBle;
  bool enableMdns;
  bool enableUwb;
}

/// Temporary off-grid hotspot credentials created by Android LocalOnlyHotspot
/// or WifiP2pManager SoftAP fallback.
class HotspotCredentials {
  HotspotCredentials({
    required this.ssid,
    required this.passphrase,
    required this.hostIp,
    required this.portHint,
    required this.isWifiDirectFallback,
  });

  String ssid;
  String passphrase;
  String hostIp;
  int portHint;
  bool isWifiDirectFallback;
}

/// A nearby BurnDrop peer discovered via BLE, mDNS, Multipeer, or Nearby.
class DiscoveredPeer {
  DiscoveredPeer({
    required this.peerId,
    required this.displayName,
    required this.os,
    required this.role,
    required this.capabilitiesMask,
    required this.sessionNonceHex,
    required this.transportHint,
    this.sessionId,
    this.rssi,
    this.distanceMeters,
    this.lanHost,
    this.lanPort,
  });

  String peerId;
  String displayName;
  TransportOs os;
  TransportRole role;
  int capabilitiesMask;

  /// Optional 32-char lowercase hex session id resolved from mDNS `sid=` TXT.
  String? sessionId;
  String sessionNonceHex;
  TransportHint transportHint;
  int? rssi;
  double? distanceMeters;
  String? lanHost;
  int? lanPort;
}

/// Audio waveform & duration metadata returned by [TransportHostApi.analyzeAudioFile].
class AudioAnalysisResult {
  AudioAnalysisResult({
    required this.durationMs,
    required this.sampleRate,
    required this.channels,
    required this.waveformPeaks,
  });

  int durationMs;
  int sampleRate;
  int channels;

  /// Normalized peak values in `[0.0, 1.0]`.
  List<double> waveformPeaks;
}

/// Request parameters for native audio splicing, fades, gain, and re-encoding.
class AudioRenderSegmentRequest {
  AudioRenderSegmentRequest({
    required this.inputPath,
    required this.outputPath,
    required this.startMs,
    required this.endMs,
    required this.fadeInMs,
    required this.fadeOutMs,
    required this.gainDb,
    required this.outputFormat,
    required this.bitrateKbps,
  });

  String inputPath;
  String outputPath;
  int startMs;
  int endMs;
  int fadeInMs;
  int fadeOutMs;
  double gainDb;

  /// `'m4a'` or `'wav'`.
  String outputFormat;
  int bitrateKbps;
}

/// Output metadata returned by [TransportHostApi.renderAudioSegment].
class AudioRenderResult {
  AudioRenderResult({
    required this.outputPath,
    required this.durationMs,
    required this.fileSizeBytes,
    required this.mimeType,
  });

  String outputPath;
  int durationMs;
  int fileSizeBytes;
  String mimeType;
}

/// Dart -> Native Kotlin (Android) & Swift (iOS) transport host API
/// (`docs/ARCHITECTURE.md` §10).
@HostApi()
abstract class TransportHostApi {
  @async
  NativeCapabilities getCapabilities();

  @async
  PermissionStatusResult requestPermissions();

  @async
  void startDiscovery(DiscoveryConfig config);

  @async
  void stopDiscovery();

  @async
  void connectBlePeer(String peerId);

  /// Sends a fragmented BLE message on [channel]:
  /// `'handshake'` -> `8d2f4102-9c74-4b5e-a316-5f8e2c10d4a1`
  /// `'control'`   -> `8d2f4103-9c74-4b5e-a316-5f8e2c10d4a1`
  @async
  void sendBleControlMessage(String peerId, String channel, Uint8List payload);

  @async
  void disconnectBlePeer(String peerId);

  @async
  void startUwbRanging(String peerId, Uint8List peerConfigBytes);

  @async
  void stopUwbRanging();

  @async
  HotspotCredentials startLocalHotspot();

  @async
  void stopLocalHotspot();

  @async
  bool joinHotspot(String ssid, String passphrase);

  @async
  void leaveHotspot(String ssid);

  /// Opens a non-IP native P2P byte-pipe (MultipeerConnectivity on iOS or
  /// Nearby Connections STREAM on Android), returning `channelId`.
  @async
  String openP2pChannel(String peerId);

  /// Async write with native backpressure carrying length-prefixed wire bytes.
  @async
  void writeP2pChannel(String channelId, Uint8List data);

  @async
  void closeP2pChannel(String channelId);

  @async
  void startForegroundTransferService(
    String title,
    String subtitle,
    int progress,
  );

  @async
  void updateForegroundTransferProgress(String subtitle, int progress);

  @async
  void stopForegroundTransferService();

  /// Returns current non-loopback IPv4 address on Wi-Fi / hotspot interface.
  @async
  String? getLocalIpAddress();

  /// Returns free storage bytes available on the filesystem containing [path],
  /// or -1 if unavailable.
  @async
  int getAvailableStorageBytes(String path);

  /// Analyzes any local audio file (MP3/M4A/AAC/FLAC/WAV/OGG) using native codecs
  /// and returns duration + [bucketCount] normalized waveform peak buckets.
  @async
  AudioAnalysisResult analyzeAudioFile(String filePath, int bucketCount);

  /// Splices, applies dB gain + cosine fades, and exports to `.m4a` (AAC) or `.wav`.
  @async
  AudioRenderResult renderAudioSegment(AudioRenderSegmentRequest request);

  /// Drains any external audio files shared to BurnDrop via OS Share Sheet / Open-In.
  @async
  List<String> consumePendingSharedFiles();
}

/// Native Kotlin (Android) & Swift (iOS) -> Dart callback API
/// (`docs/ARCHITECTURE.md` §10).
@FlutterApi()
abstract class TransportFlutterApi {
  void onPeerDiscovered(DiscoveredPeer peer);

  void onPeerLost(String peerId);

  /// `triggerTier` is `'uwb'` or `'ble_rssi_tap'`.
  void onProximityLockOn(
    String peerId,
    String triggerTier,
    double? distanceMeters,
  );

  /// `channel` is `'handshake'` or `'control'`.
  void onBleControlMessage(String peerId, String channel, Uint8List payload);

  void onUwbLocalConfigReady(String peerId, Uint8List localConfigBytes);

  void onP2pChannelOpened(String channelId, String peerId);

  void onP2pChannelData(String channelId, Uint8List data);

  void onP2pChannelClosed(String channelId, String? reason);

  void onLinkStateChanged(String state, String? detail);

  void onNativeError(String code, String message);

  /// Fired when external audio files are received via OS Share Sheet / Open-In while running.
  void onSharedFilesReceived(List<String> filePaths);
}
