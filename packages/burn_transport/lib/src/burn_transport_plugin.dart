import 'dart:async';

import 'package:flutter/services.dart';

import 'transport_api.g.dart';

/// Locked BLE channel names passed to [BurnTransportClient.sendBleControlMessage].
abstract final class BleControlChannel {
  static const String handshake = 'handshake';
  static const String control = 'control';
}

/// Immutable event emitted when native proximity triggers head-to-head lock-on.
class ProximityLockOnEvent {
  const ProximityLockOnEvent({
    required this.peerId,
    required this.triggerTier,
    this.distanceMeters,
  });

  final String peerId;

  /// `'uwb'` or `'ble_rssi_tap'`.
  final String triggerTier;
  final double? distanceMeters;
}

/// Immutable event carrying a reassembled BLE `HANDSHAKE` or `CONTROL` payload.
class BleControlEvent {
  const BleControlEvent({
    required this.peerId,
    required this.channel,
    required this.payload,
  });

  final String peerId;

  /// `'handshake'` or `'control'`.
  final String channel;
  final Uint8List payload;
}

/// Immutable event emitted when local UWB config parameters are ready to send.
class UwbConfigEvent {
  const UwbConfigEvent({required this.peerId, required this.localConfigBytes});

  final String peerId;
  final Uint8List localConfigBytes;
}

/// Immutable event emitted when a peer opens an inbound P2P byte-pipe channel.
class P2pChannelOpenedEvent {
  const P2pChannelOpenedEvent({required this.channelId, required this.peerId});

  final String channelId;
  final String peerId;
}

/// Immutable event carrying raw bytes received over a native P2P byte-pipe.
class P2pChannelDataEvent {
  const P2pChannelDataEvent({required this.channelId, required this.data});

  final String channelId;
  final Uint8List data;
}

/// Immutable event emitted when a native P2P byte-pipe closes.
class P2pChannelClosedEvent {
  const P2pChannelClosedEvent({required this.channelId, this.reason});

  final String channelId;
  final String? reason;
}

/// Immutable event reporting native link state transitions.
class LinkStateEvent {
  const LinkStateEvent({required this.state, this.detail});

  final String state;
  final String? detail;
}

/// Immutable event reporting a non-fatal or asynchronous native transport error.
class NativeErrorEvent {
  const NativeErrorEvent({required this.code, required this.message});

  final String code;
  final String message;
}

/// Mockable high-level interface to the native proximity & P2P transport layer.
abstract interface class BurnTransportClient {
  Stream<DiscoveredPeer> get peerDiscovered;
  Stream<String> get peerLost;
  Stream<ProximityLockOnEvent> get proximityLockOn;
  Stream<BleControlEvent> get bleControlMessages;
  Stream<UwbConfigEvent> get uwbLocalConfigReady;
  Stream<P2pChannelOpenedEvent> get p2pChannelOpened;
  Stream<P2pChannelDataEvent> get p2pChannelData;
  Stream<P2pChannelClosedEvent> get p2pChannelClosed;
  Stream<LinkStateEvent> get linkStateChanged;
  Stream<NativeErrorEvent> get nativeErrors;
  Stream<List<String>> get sharedFilesReceived;

  Future<NativeCapabilities> getCapabilities();
  Future<PermissionStatusResult> requestPermissions();
  Future<void> startDiscovery(DiscoveryConfig config);
  Future<void> stopDiscovery();
  Future<void> connectBlePeer(String peerId);
  Future<void> sendBleControlMessage(
    String peerId,
    String channel,
    Uint8List payload,
  );
  Future<void> disconnectBlePeer(String peerId);
  Future<void> startUwbRanging(String peerId, Uint8List peerConfigBytes);
  Future<void> stopUwbRanging();
  Future<HotspotCredentials> startLocalHotspot();
  Future<void> stopLocalHotspot();
  Future<bool> joinHotspot(String ssid, String passphrase);
  Future<void> leaveHotspot(String ssid);
  Future<String> openP2pChannel(String peerId);
  Future<void> writeP2pChannel(String channelId, Uint8List data);
  Future<void> closeP2pChannel(String channelId);
  Future<void> startForegroundTransferService(
    String title,
    String subtitle,
    int progress,
  );
  Future<void> updateForegroundTransferProgress(String subtitle, int progress);
  Future<void> stopForegroundTransferService();
  Future<String?> getLocalIpAddress();
  Future<int> getAvailableStorageBytes(String path);
  Future<AudioAnalysisResult> analyzeAudioFile(String filePath, int bucketCount);
  Future<AudioRenderResult> renderAudioSegment(
    AudioRenderSegmentRequest request,
  );
  Future<List<String>> consumePendingSharedFiles();
  Future<void> dispose();
}

/// Production Pigeon-backed implementation of [BurnTransportClient].
class BurnTransportPlugin implements BurnTransportClient, TransportFlutterApi {
  BurnTransportPlugin({
    TransportHostApi? hostApi,
    BinaryMessenger? binaryMessenger,
    bool registerFlutterApi = true,
  }) : _hostApi = hostApi ?? TransportHostApi(binaryMessenger: binaryMessenger) {
    if (registerFlutterApi) {
      TransportFlutterApi.setUp(this, binaryMessenger: binaryMessenger);
      _registered = true;
      _binaryMessenger = binaryMessenger;
    }
  }

  final TransportHostApi _hostApi;
  BinaryMessenger? _binaryMessenger;
  bool _registered = false;
  bool _disposed = false;

  final _peerDiscovered = StreamController<DiscoveredPeer>.broadcast();
  final _peerLost = StreamController<String>.broadcast();
  final _proximityLockOn = StreamController<ProximityLockOnEvent>.broadcast();
  final _bleControl = StreamController<BleControlEvent>.broadcast();
  final _uwbLocalConfig = StreamController<UwbConfigEvent>.broadcast();
  final _p2pOpened = StreamController<P2pChannelOpenedEvent>.broadcast();
  final _p2pData = StreamController<P2pChannelDataEvent>.broadcast();
  final _p2pClosed = StreamController<P2pChannelClosedEvent>.broadcast();
  final _linkState = StreamController<LinkStateEvent>.broadcast();
  final _nativeError = StreamController<NativeErrorEvent>.broadcast();
  final _sharedFiles = StreamController<List<String>>.broadcast();

  @override
  Stream<DiscoveredPeer> get peerDiscovered => _peerDiscovered.stream;

  @override
  Stream<String> get peerLost => _peerLost.stream;

  @override
  Stream<ProximityLockOnEvent> get proximityLockOn => _proximityLockOn.stream;

  @override
  Stream<BleControlEvent> get bleControlMessages => _bleControl.stream;

  @override
  Stream<UwbConfigEvent> get uwbLocalConfigReady => _uwbLocalConfig.stream;

  @override
  Stream<P2pChannelOpenedEvent> get p2pChannelOpened => _p2pOpened.stream;

  @override
  Stream<P2pChannelDataEvent> get p2pChannelData => _p2pData.stream;

  @override
  Stream<P2pChannelClosedEvent> get p2pChannelClosed => _p2pClosed.stream;

  @override
  Stream<LinkStateEvent> get linkStateChanged => _linkState.stream;

  @override
  Stream<NativeErrorEvent> get nativeErrors => _nativeError.stream;

  @override
  Stream<List<String>> get sharedFilesReceived => _sharedFiles.stream;

  // --- TransportHostApi forwarding ---

  @override
  Future<NativeCapabilities> getCapabilities() => _hostApi.getCapabilities();

  @override
  Future<PermissionStatusResult> requestPermissions() =>
      _hostApi.requestPermissions();

  @override
  Future<void> startDiscovery(DiscoveryConfig config) =>
      _hostApi.startDiscovery(config);

  @override
  Future<void> stopDiscovery() => _hostApi.stopDiscovery();

  @override
  Future<void> connectBlePeer(String peerId) => _hostApi.connectBlePeer(peerId);

  @override
  Future<void> sendBleControlMessage(
    String peerId,
    String channel,
    Uint8List payload,
  ) =>
      _hostApi.sendBleControlMessage(peerId, channel, payload);

  @override
  Future<void> disconnectBlePeer(String peerId) =>
      _hostApi.disconnectBlePeer(peerId);

  @override
  Future<void> startUwbRanging(String peerId, Uint8List peerConfigBytes) =>
      _hostApi.startUwbRanging(peerId, peerConfigBytes);

  @override
  Future<void> stopUwbRanging() => _hostApi.stopUwbRanging();

  @override
  Future<HotspotCredentials> startLocalHotspot() =>
      _hostApi.startLocalHotspot();

  @override
  Future<void> stopLocalHotspot() => _hostApi.stopLocalHotspot();

  @override
  Future<bool> joinHotspot(String ssid, String passphrase) =>
      _hostApi.joinHotspot(ssid, passphrase);

  @override
  Future<void> leaveHotspot(String ssid) => _hostApi.leaveHotspot(ssid);

  @override
  Future<String> openP2pChannel(String peerId) =>
      _hostApi.openP2pChannel(peerId);

  @override
  Future<void> writeP2pChannel(String channelId, Uint8List data) =>
      _hostApi.writeP2pChannel(channelId, data);

  @override
  Future<void> closeP2pChannel(String channelId) =>
      _hostApi.closeP2pChannel(channelId);

  @override
  Future<void> startForegroundTransferService(
    String title,
    String subtitle,
    int progress,
  ) =>
      _hostApi.startForegroundTransferService(title, subtitle, progress);

  @override
  Future<void> updateForegroundTransferProgress(
    String subtitle,
    int progress,
  ) =>
      _hostApi.updateForegroundTransferProgress(subtitle, progress);

  @override
  Future<void> stopForegroundTransferService() =>
      _hostApi.stopForegroundTransferService();

  @override
  Future<String?> getLocalIpAddress() => _hostApi.getLocalIpAddress();

  @override
  Future<int> getAvailableStorageBytes(String path) =>
      _hostApi.getAvailableStorageBytes(path);

  @override
  Future<AudioAnalysisResult> analyzeAudioFile(
    String filePath,
    int bucketCount,
  ) =>
      _hostApi.analyzeAudioFile(filePath, bucketCount);

  @override
  Future<AudioRenderResult> renderAudioSegment(
    AudioRenderSegmentRequest request,
  ) =>
      _hostApi.renderAudioSegment(request);

  @override
  Future<List<String>> consumePendingSharedFiles() =>
      _hostApi.consumePendingSharedFiles();

  // --- TransportFlutterApi callbacks ---

  @override
  void onPeerDiscovered(DiscoveredPeer peer) {
    if (!_disposed) _peerDiscovered.add(peer);
  }

  @override
  void onPeerLost(String peerId) {
    if (!_disposed) _peerLost.add(peerId);
  }

  @override
  void onProximityLockOn(
    String peerId,
    String triggerTier,
    double? distanceMeters,
  ) {
    if (!_disposed) {
      _proximityLockOn.add(
        ProximityLockOnEvent(
          peerId: peerId,
          triggerTier: triggerTier,
          distanceMeters: distanceMeters,
        ),
      );
    }
  }

  @override
  void onBleControlMessage(String peerId, String channel, Uint8List payload) {
    if (!_disposed) {
      _bleControl.add(
        BleControlEvent(peerId: peerId, channel: channel, payload: payload),
      );
    }
  }

  @override
  void onUwbLocalConfigReady(String peerId, Uint8List localConfigBytes) {
    if (!_disposed) {
      _uwbLocalConfig.add(
        UwbConfigEvent(peerId: peerId, localConfigBytes: localConfigBytes),
      );
    }
  }

  @override
  void onP2pChannelOpened(String channelId, String peerId) {
    if (!_disposed) {
      _p2pOpened.add(P2pChannelOpenedEvent(channelId: channelId, peerId: peerId));
    }
  }

  @override
  void onP2pChannelData(String channelId, Uint8List data) {
    if (!_disposed) {
      _p2pData.add(P2pChannelDataEvent(channelId: channelId, data: data));
    }
  }

  @override
  void onP2pChannelClosed(String channelId, String? reason) {
    if (!_disposed) {
      _p2pClosed.add(P2pChannelClosedEvent(channelId: channelId, reason: reason));
    }
  }

  @override
  void onLinkStateChanged(String state, String? detail) {
    if (!_disposed) {
      _linkState.add(LinkStateEvent(state: state, detail: detail));
    }
  }

  @override
  void onNativeError(String code, String message) {
    if (!_disposed) {
      _nativeError.add(NativeErrorEvent(code: code, message: message));
    }
  }

  @override
  void onSharedFilesReceived(List<String> filePaths) {
    if (!_disposed) {
      _sharedFiles.add(filePaths);
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    if (_registered) {
      TransportFlutterApi.setUp(null, binaryMessenger: _binaryMessenger);
      _registered = false;
    }
    await Future.wait([
      _peerDiscovered.close(),
      _peerLost.close(),
      _proximityLockOn.close(),
      _bleControl.close(),
      _uwbLocalConfig.close(),
      _p2pOpened.close(),
      _p2pData.close(),
      _p2pClosed.close(),
      _linkState.close(),
      _nativeError.close(),
      _sharedFiles.close(),
    ]);
  }
}
