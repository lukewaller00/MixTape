/// Riverpod [BurnController] & providers orchestrating proximity discovery,
/// Nearby Radar, QR Burn Code fallback, off-grid hotspot / P2P byte-pipe
/// setup, resumable sessions, and foreground service updates for `@flutter-ui`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:burn_transport/burn_transport.dart';
import 'package:cryptography/cryptography.dart' as c;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../app/providers.dart';
import '../../../core/models/models.dart';
import '../domain/burn_ports.dart';
import '../domain/protocol_constants.dart';
import '../domain/transfer_models.dart';
import '../domain/transfer_state.dart';
import 'crypto_engine.dart';
import 'data_plane_transport.dart';
import 'qr_burn_code.dart';
import 'staging_manager.dart';
import 'transfer_orchestrator.dart';

/// Singleton native Pigeon transport client (overrideable with a mock/fake in tests).
final burnTransportClientProvider = Provider<BurnTransportClient>((ref) {
  final plugin = BurnTransportPlugin();
  ref.onDispose(() {
    plugin.dispose();
  });
  return plugin;
});

/// Production [BurnLibraryGateway] wired to Drift [LibraryRepository] + [LibraryStorage].
final burnLibraryGatewayProvider = Provider<BurnLibraryGateway>((ref) {
  return DriftBurnLibraryGateway(
    libraryRepository: ref.watch(libraryRepositoryProvider),
    storage: ref.watch(libraryStorageProvider),
  );
});

/// Resumable `.part` staging manager using native storage space probes when available.
final burnStagingManagerProvider = Provider<BurnStagingManager>((ref) {
  final storage = ref.watch(libraryStorageProvider);
  final transport = ref.watch(burnTransportClientProvider);
  return BurnStagingManager(
    storage: storage,
    freeSpaceProbe: (dir) async {
      try {
        final avail = await transport.getAvailableStorageBytes(dir.path);
        if (avail >= 0) return avail;
      } catch (_) {}
      return null;
    },
  );
});

/// Wire protocol orchestrator provider.
final transferOrchestratorProvider = Provider<TransferOrchestrator>((ref) {
  return TransferOrchestrator();
});

/// Reactive list of non-expired resumable transfer sessions for shelf/resume banners.
final resumableSessionsProvider =
    FutureProvider<List<TransferSessionRecord>>((ref) async {
  // Re-evaluate whenever transfer_sessions changes.
  ref.watch(transferSessionsProvider);
  return ref.watch(transferSessionRepositoryProvider).listResumable();
});

/// Hero Riverpod controller driving Send Burn, Receive CD, Nearby Radar,
/// QR Burn Code, Proximity Lock-On, Duplicate resolution, and Resume flows.
final burnControllerProvider =
    NotifierProvider<BurnController, BurnSessionState>(BurnController.new);

class BurnController extends Notifier<BurnSessionState> {
  static const _uuid = Uuid();
  final BurnCryptoEngine _crypto = BurnCryptoEngine();

  final List<StreamSubscription<Object?>> _subs = [];
  final Map<String, DiscoveredPeer> _peersById = {};

  TcpBurnServer? _tcpServer;
  StreamSubscription<TcpDataPlaneTransport>? _tcpAcceptSub;
  TransferCancelToken? _activeCancel;
  Completer<OfferDecision>? _pendingOfferDecision;

  // Armed sender session context.
  OutgoingAlbum? _armedOutgoing;
  c.SimpleKeyPair? _localKeyPair;
  Uint8List? _localPublicKey;
  Uint8List? _sessionNonce;
  String? _armedSessionId;
  String? _activeHotspotSsid;
  String? _joinedHotspotSsid;
  String? _lastHost;
  int? _lastPort;
  Uint8List? _lastPinnedPubKey;
  bool _inFlightTransfer = false;
  bool _fgsActive = false;
  bool _disposed = false;

  /// Monotonic generation counter incremented on every [_teardownAll] so
  /// unwinding cancelled/previous async transfers can never clobber fresh state
  /// or reset [_inFlightTransfer] for a newer session.
  int _runEpoch = 0;

  // Per-peer BLE control handshake state (for proximity lock-on / BLE flow).
  final Map<String, _BlePeerContext> _blePeers = {};
  final Set<String> _bleHandshakeSentTo = {};
  _BlePeerContext? _pendingBleOobContext;

  /// Serializes incoming BLE `HANDSHAKE` and `CONTROL` events in FIFO order so
  /// `CONTROL` cannot race ahead of async `deriveBleKeys` in `HANDSHAKE`.
  Future<void> _bleQueue = Future<void>.value();

  bool _isStale([int? epoch]) =>
      _disposed || (epoch != null && epoch != _runEpoch);

  void _patch(
    BurnSessionState Function(BurnSessionState s) updater, {
    int? epoch,
  }) {
    if (_isStale(epoch)) return;
    state = updater(state);
  }

  @override
  BurnSessionState build() {
    _disposed = false;
    _attachTransportListeners();
    ref.onDispose(() {
      _disposed = true;
      _runEpoch++;
      for (final sub in _subs) {
        unawaited(sub.cancel());
      }
      _subs.clear();
      unawaited(_teardownAll(resetState: false));
    });
    unawaited(refreshCapabilities());
    unawaited(refreshResumableSessions());
    return const BurnSessionState();
  }

  BurnTransportClient get _transport => ref.read(burnTransportClientProvider);
  BurnLibraryGateway get _libraryGateway =>
      ref.read(burnLibraryGatewayProvider);
  BurnStagingManager get _stagingManager =>
      ref.read(burnStagingManagerProvider);
  TransferOrchestrator get _orchestrator =>
      ref.read(transferOrchestratorProvider);
  TransferSessionRepository get _sessionRepo =>
      ref.read(transferSessionRepositoryProvider);
  SettingsRepository get _settingsRepo => ref.read(settingsRepositoryProvider);

  // -------------------------------------------------------------------------
  // Capabilities, Permissions & Resumable Sessions
  // -------------------------------------------------------------------------

  Future<NativeCapabilities?> refreshCapabilities() async {
    try {
      final caps = await _transport.getCapabilities();
      _patch((s) => s.copyWith(capabilities: caps));
      return caps;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<PermissionStatusResult?> requestPermissions() async {
    try {
      final res = await _transport.requestPermissions();
      _patch((s) => s.copyWith(permissionStatus: res));
      if (_disposed) return res;
      await refreshCapabilities();
      return res;
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      _patch((s) => s.copyWith(statusDetail: e.message ?? e.code));
      return null;
    }
  }

  Future<void> refreshResumableSessions() async {
    try {
      final sessions = await _sessionRepo.listResumable();
      _patch((s) => s.copyWith(resumableSessions: sessions));
    } catch (_) {}
  }

  void setAutoAcceptReceive(bool enabled) {
    _patch((s) => s.copyWith(autoAcceptReceive: enabled));
  }

  // -------------------------------------------------------------------------
  // SENDER FLOW — Arm Album for Head-to-Head / Radar / QR / Same-LAN Burn
  // -------------------------------------------------------------------------

  Future<void> armSend(
    String albumId, {
    String? resumeSessionId,
    InternetAddress? bindAddress,
  }) async {
    await _teardownAll(resetState: false);
    if (_disposed) return;
    final epoch = _runEpoch;
    _peersById.clear();

    TcpBurnServer? boundServer;
    try {
      final settings = await _settingsRepo.load();
      if (_isStale(epoch)) return;
      final deviceName = settings.deviceDisplayName.trim().isEmpty
          ? 'BurnDrop Phone'
          : settings.deviceDisplayName.trim();
      final sessionId = resumeSessionId ?? _uuid.v4();
      final outgoing = await _libraryGateway.loadOutgoingAlbum(
        albumId: albumId,
        sessionId: sessionId,
        burnedFromName: deviceName,
      );
      if (_isStale(epoch)) return;

      final keyPair = await _crypto.generateKeyPair();
      final pubKey = await _crypto.extractPublicKeyBytes(keyPair);
      final nonce = _crypto.randomBytes(BurnProtocol.sessionNonceBytes);
      if (_isStale(epoch)) return;

      final server = await TcpBurnServer.bind(address: bindAddress);
      boundServer = server;
      if (_isStale(epoch)) {
        await server.close();
        return;
      }
      _tcpServer = server;
      _armedOutgoing = outgoing;
      _localKeyPair = keyPair;
      _localPublicKey = pubKey;
      _sessionNonce = nonce;
      _armedSessionId = sessionId;

      final hostIp = await _resolveBestLocalIp() ?? '127.0.0.1';
      if (_isStale(epoch)) return;
      final qr = BurnQrCodec.encode(
        BurnQrPayload(
          sessionIdBytes: SessionIdCodec.parseToBytes(sessionId),
          sessionNonce: nonce,
          senderPublicKey: pubKey,
          host: hostIp,
          port: server.port,
          deviceLabel: _truncateLabel(deviceName),
          hasLanEndpoint: hostIp != '127.0.0.1',
        ),
      );

      final storage = ref.read(libraryStorageProvider);
      final albumDetail =
          await ref.read(libraryRepositoryProvider).getAlbum(albumId);
      if (_isStale(epoch)) return;
      final coverFilePath = albumDetail?.album.coverPath != null
          ? storage.resolveLibraryFile(albumDetail!.album.coverPath!).path
          : null;

      _patch(
        (s) => s.copyWith(
          state: TransferState.readyToBurn,
          direction: TransferDirection.send,
          sessionId: sessionId,
          albumId: albumId,
          albumTitle: outgoing.manifest.albumTitle,
          artistName: outgoing.manifest.artistName,
          trackCount: outgoing.manifest.trackCount,
          totalBytes: outgoing.manifest.totalBytes,
          coverFilePath: coverFilePath,
          coverBytes: outgoing.coverBytes,
          qrPayload: qr,
          endpointHint: '$hostIp:${server.port}',
          transportLabel: 'Same Wi-Fi / QR',
          progress: TransferProgressSnapshot(
            totalBytes: outgoing.manifest.totalBytes,
            transferredBytes: 0,
            currentFileIndex: 0,
            fileCount: outgoing.manifest.trackCount,
          ),
          discoveredPeers: const [],
          pendingOffer: null,
          completedAlbum: null,
          failure: null,
          sasCode: null,
          statusDetail:
              'Touch phones head-to-head, tap a nearby device, or scan QR',
        ),
        epoch: epoch,
      );

      // Listen for incoming TCP Receiver connections.
      _tcpAcceptSub = server.incomingConnections.listen(
        (tcpTransport) {
          if (_isStale(epoch)) {
            unawaited(tcpTransport.close());
            return;
          }
          final bleOob = _pendingBleOobContext;
          _pendingBleOobContext = null;
          unawaited(
            _handleIncomingSenderConnection(
              tcpTransport,
              expectedPeerPublicKey: bleOob?.remotePublicKey,
              oobBlePsk: bleOob?.bleKeys.oobBlePsk,
            ),
          );
        },
        onError: (Object err) {
          if (_isStale(epoch)) return;
          if (state.state == TransferState.readyToBurn) {
            _patch(
              (s) => s.copyWith(statusDetail: 'Listener error: $err'),
              epoch: epoch,
            );
          }
        },
      );

      // Start native BLE + mDNS `_cdburn._tcp` discovery (best-effort if hardware/perms missing).
      await _startNativeDiscovery(
        role: TransportRole.send,
        deviceName: deviceName,
        sessionId: sessionId,
        sessionNonce: nonce,
        tcpPort: server.port,
        epoch: epoch,
      );
    } catch (e) {
      if (_isStale(epoch)) {
        if (boundServer != null && identical(boundServer, _tcpServer)) {
          _tcpServer = null;
        }
        await boundServer?.close();
        return;
      }
      _patch(
        (s) => s.copyWith(
          state: TransferState.failed,
          failure: TransferFailure(
            TransferErrorCode.internal,
            'Unable to prepare album for burn: $e',
          ),
        ),
        epoch: epoch,
      );
    }
  }

  /// Starts Android `LocalOnlyHotspot` (or WifiP2p SoftAP fallback) for off-grid
  /// iOS <-> Android transfers and refreshes the `BURN1:` QR payload with the
  /// hotspot credentials so the receiver can auto-join seamlessly.
  Future<HotspotCredentials?> enableOffGridHotspotForSend() async {
    final epoch = _runEpoch;
    final sessionId = _armedSessionId;
    final pubKey = _localPublicKey;
    final nonce = _sessionNonce;
    final server = _tcpServer;
    if (sessionId == null || pubKey == null || nonce == null || server == null) {
      return null;
    }

    try {
      final creds = await _transport.startLocalHotspot();
      if (_isStale(epoch)) {
        unawaited(_transport.stopLocalHotspot().catchError((Object _) {}));
        return null;
      }
      _activeHotspotSsid = creds.ssid;
      final settings = await _settingsRepo.load();
      if (_isStale(epoch)) return null;
      final qr = BurnQrCodec.encode(
        BurnQrPayload(
          sessionIdBytes: SessionIdCodec.parseToBytes(sessionId),
          sessionNonce: nonce,
          senderPublicKey: pubKey,
          host: creds.hostIp,
          port: server.port,
          hotspotSsid: creds.ssid,
          hotspotPassphrase: creds.passphrase,
          deviceLabel: _truncateLabel(settings.deviceDisplayName),
          hasLanEndpoint: false,
        ),
      );
      _patch(
        (s) => s.copyWith(
          qrPayload: qr,
          hotspotSsid: creds.ssid,
          endpointHint: '${creds.hostIp}:${server.port}',
          transportLabel: creds.isWifiDirectFallback
              ? 'Wi-Fi Direct Hotspot'
              : 'Off-Grid Hotspot',
          statusDetail:
              'Hotspot "${creds.ssid}" active — scan QR or tap nearby',
        ),
        epoch: epoch,
      );
      return creds;
    } on PlatformException catch (e) {
      _patch(
        (s) => s.copyWith(
          statusDetail: 'Hotspot unavailable: ${e.message ?? e.code}',
        ),
        epoch: epoch,
      );
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  Future<void> _handleIncomingSenderConnection(
    DataPlaneTransport transport, {
    Uint8List? expectedPeerPublicKey,
    Uint8List? oobBlePsk,
    String? peerName,
    PeerOs peerOs = PeerOs.unknown,
  }) async {
    final epoch = _runEpoch;
    if (_disposed || _inFlightTransfer) {
      await transport.close();
      return;
    }
    final outgoing = _armedOutgoing;
    final sessionId = _armedSessionId;
    final keyPair = _localKeyPair;
    if (outgoing == null || sessionId == null || keyPair == null) {
      await transport.close();
      return;
    }

    _inFlightTransfer = true;
    final cancelToken = TransferCancelToken();
    _activeCancel = cancelToken;

    await _startFgs(
      title: 'Burning ${outgoing.manifest.albumTitle}',
      subtitle: 'Connecting to ${peerName ?? "receiver"}…',
      progress: 0,
    );
    if (_isStale(epoch)) {
      await transport.close();
      return;
    }

    try {
      final outcome = await _orchestrator.runSender(
        transport: transport,
        outgoing: outgoing,
        sessionId: sessionId,
        localKeyPair: keyPair,
        expectedPeerPublicKey: expectedPeerPublicKey,
        oobBlePsk: oobBlePsk,
        allowZeroSessionIdJoin: expectedPeerPublicKey == null,
        peerName: peerName,
        peerOs: peerOs,
        sessionRepository: _sessionRepo,
        cancelToken: cancelToken,
        onStateChange: (phase) {
          _patch((s) => s.copyWith(state: phase), epoch: epoch);
        },
        onSasReady: (sas) {
          _patch((s) => s.copyWith(sasCode: sas), epoch: epoch);
        },
        onProgress: (progress) {
          if (_isStale(epoch)) return;
          _patch(
            (s) => s.copyWith(
              progress: progress,
              resumeFileIndex: progress.currentFileIndex,
            ),
            epoch: epoch,
          );
          unawaited(
            _updateFgs(
              'Track ${progress.currentFileIndex + 1}/${progress.fileCount} • ${progress.percent}%',
              progress.percent,
            ),
          );
        },
      );

      if (_isStale(epoch)) return;

      switch (outcome) {
        case SendCompleted(:final result):
          _patch(
            (s) => s.copyWith(
              state: TransferState.completed,
              sasCode: result.sasCode,
              statusDetail: result.summary,
            ),
            epoch: epoch,
          );
          await _stopDiscoveryAndHotspot();
        case SendPaused(:final lastAckedPoint, :final reason):
          _patch(
            (s) => s.copyWith(
              state: TransferState.pausedResumable,
              resumeFileIndex: lastAckedPoint.fileIndex,
              statusDetail: 'Connection paused ($reason) — waiting to resume',
            ),
            epoch: epoch,
          );
        case SendCancelled(:final reason):
          _patch(
            (s) => s.copyWith(
              state: TransferState.cancelled,
              statusDetail: reason,
            ),
            epoch: epoch,
          );
      }
    } on TransferFailedException catch (e) {
      _patch(
        (s) => s.copyWith(
          state: TransferState.failed,
          failure: e.toFailure(),
          statusDetail: e.message,
        ),
        epoch: epoch,
      );
    } catch (e) {
      _patch(
        (s) => s.copyWith(
          state: TransferState.failed,
          failure: TransferFailure(TransferErrorCode.internal, e.toString()),
          statusDetail: e.toString(),
        ),
        epoch: epoch,
      );
    } finally {
      if (!_isStale(epoch)) {
        _inFlightTransfer = false;
        await _stopFgs();
        await refreshResumableSessions();
      }
    }
  }

  // -------------------------------------------------------------------------
  // RECEIVER FLOW — Blank CD / Nearby Radar / QR Scan / Resume
  // -------------------------------------------------------------------------

  Future<void> armReceive({bool autoAccept = false}) async {
    await _teardownAll(resetState: false);
    if (_disposed) return;
    final epoch = _runEpoch;
    _peersById.clear();

    final settings = await _settingsRepo.load();
    if (_isStale(epoch)) return;
    final deviceName = settings.deviceDisplayName.trim().isEmpty
        ? 'BurnDrop Phone'
        : settings.deviceDisplayName.trim();
    final nonce = _crypto.randomBytes(BurnProtocol.sessionNonceBytes);
    final keyPair = await _crypto.generateKeyPair();
    final pubKey = await _crypto.extractPublicKeyBytes(keyPair);
    if (_isStale(epoch)) return;

    _localKeyPair = keyPair;
    _localPublicKey = pubKey;
    _sessionNonce = nonce;

    _patch(
      (s) => s.copyWith(
        state: TransferState.readyToReceive,
        direction: TransferDirection.receive,
        autoAcceptReceive: autoAccept,
        sessionId: null,
        albumId: null,
        albumTitle: null,
        artistName: null,
        trackCount: 0,
        totalBytes: 0,
        coverFilePath: null,
        coverBytes: null,
        peerName: null,
        sasCode: null,
        qrPayload: null,
        pendingOffer: null,
        completedAlbum: null,
        failure: null,
        progress: TransferProgressSnapshot.zero,
        discoveredPeers: const [],
        statusDetail:
            'Blank CD ready — touch phones, tap a sender, or scan QR',
      ),
      epoch: epoch,
    );

    await _startNativeDiscovery(
      role: TransportRole.receive,
      deviceName: deviceName,
      sessionId: null,
      sessionNonce: nonce,
      tcpPort: 0,
      epoch: epoch,
    );
    if (_isStale(epoch)) return;
    await refreshResumableSessions();
  }

  /// Connects directly to a peer card tapped in **Nearby Radar**.
  Future<void> selectPeer(DiscoveredPeer peer) async {
    if (_disposed || _inFlightTransfer) return;

    final peerOs = _mapTransportOs(peer.os);
    _patch((s) => s.copyWith(
      peerName: peer.displayName,
      peerOs: peerOs,
      statusDetail: 'Connecting to ${peer.displayName}…',
    ));

    if (_disposed) return;
    if (state.isSending) {
      // Sender tapped a receiver on Radar: initiate BLE handshake or native P2P.
      if (peer.transportHint == TransportHint.multipeer ||
          peer.transportHint == TransportHint.nearby) {
        await _openAndRunP2p(peer, isSender: true);
      } else {
        await _initiateBleHandshake(peer);
      }
      return;
    }

    // Receiver tapped a sender on Radar!
    // Priority 1: Same-LAN mDNS resolved TCP endpoint (zero OS prompts!).
    if (peer.lanHost != null &&
        peer.lanHost!.isNotEmpty &&
        peer.lanPort != null &&
        peer.lanPort! > 0) {
      await connectTcpReceiver(
        host: peer.lanHost!,
        port: peer.lanPort!,
        sessionId: peer.sessionId,
        peerName: peer.displayName,
        peerOs: peerOs,
        transportLabel: 'Same Wi-Fi',
      );
      return;
    }

    // Priority 2/3: Native P2P byte-pipe (iOS Multipeer AWDL or Android Nearby).
    if (peer.transportHint == TransportHint.multipeer ||
        peer.transportHint == TransportHint.nearby) {
      await _openAndRunP2p(peer, isSender: false);
      return;
    }

    // Priority 5: BLE GATT handshake -> hotspot/LAN credentials -> TCP.
    await _initiateBleHandshake(peer);
  }

  /// Scans/parses a `BURN1:...` QR Burn Code, optionally joins the off-grid
  /// hotspot, pins `senderPublicKey`, and starts the encrypted receive session.
  Future<void> connectWithQrCode(String rawQrCode) async {
    if (_disposed) return;
    final epoch = _runEpoch;
    final BurnQrPayload qr;
    try {
      qr = BurnQrCodec.decode(rawQrCode);
    } on FormatException catch (e) {
      _patch(
        (s) => s.copyWith(
          state: TransferState.failed,
          failure: TransferFailure(
            TransferErrorCode.protocolViolation,
            'Invalid Burn Code QR: ${e.message}',
          ),
          statusDetail: 'Invalid Burn Code QR',
        ),
        epoch: epoch,
      );
      return;
    }

    _patch(
      (s) => s.copyWith(
        state: TransferState.dataPlaneConnecting,
        direction: TransferDirection.receive,
        sessionId: qr.sessionIdUuid,
        peerName: qr.deviceLabel,
        hotspotSsid: qr.hotspotSsid,
        transportLabel:
            qr.hasHotspotCreds ? 'Off-Grid Hotspot (QR)' : 'Direct Wi-Fi (QR)',
        failure: null,
        statusDetail: qr.hasHotspotCreds
            ? 'Joining hotspot "${qr.hotspotSsid}"…'
            : 'Connecting to ${qr.deviceLabel}…',
      ),
      epoch: epoch,
    );

    if (qr.hasHotspotCreds) {
      try {
        final joined = await _transport.joinHotspot(
          qr.hotspotSsid!,
          qr.hotspotPassphrase!,
        );
        if (_isStale(epoch)) {
          if (joined) {
            unawaited(
              _transport.leaveHotspot(qr.hotspotSsid!).catchError((Object _) {}),
            );
          }
          return;
        }
        if (!joined) {
          _patch(
            (s) => s.copyWith(
              state: TransferState.failed,
              failure: const TransferFailure(
                TransferErrorCode.userCancelled,
                'Hotspot join was declined or failed',
              ),
              statusDetail: 'Could not join hotspot "${qr.hotspotSsid}"',
            ),
            epoch: epoch,
          );
          return;
        }
        _joinedHotspotSsid = qr.hotspotSsid;
      } catch (e) {
        _patch(
          (s) => s.copyWith(
            state: TransferState.failed,
            failure: TransferFailure(
              TransferErrorCode.internal,
              'Failed to join hotspot: $e',
            ),
          ),
          epoch: epoch,
        );
        return;
      }
    }

    if (_isStale(epoch)) return;
    await connectTcpReceiver(
      host: qr.host,
      port: qr.port,
      sessionId: qr.sessionIdUuid,
      expectedPeerPublicKey: qr.senderPublicKey,
      peerName: qr.deviceLabel,
      transportLabel:
          qr.hasHotspotCreds ? 'Off-Grid Hotspot (QR)' : 'Direct Wi-Fi (QR)',
    );
  }

  /// Connects a Receiver directly over Dart TCP socket (`host:port`) — used by
  /// Same-LAN mDNS, QR Burn Code, Off-Grid Hotspot, and localhost/QA tests.
  Future<void> connectTcpReceiver({
    required String host,
    required int port,
    String? sessionId,
    Uint8List? expectedPeerPublicKey,
    Uint8List? oobBlePsk,
    String? peerName,
    PeerOs peerOs = PeerOs.unknown,
    String transportLabel = 'Direct TCP',
  }) async {
    if (_disposed || _inFlightTransfer) return;
    final epoch = _runEpoch;

    _lastHost = host;
    _lastPort = port;
    _lastPinnedPubKey = expectedPeerPublicKey;

    _patch(
      (s) => s.copyWith(
        state: TransferState.dataPlaneConnecting,
        direction: TransferDirection.receive,
        sessionId: sessionId ?? s.sessionId,
        peerName: peerName ?? s.peerName,
        peerOs: peerOs,
        transportLabel: transportLabel,
        endpointHint: '$host:$port',
        failure: null,
        statusDetail: 'Connecting to ${peerName ?? host}…',
      ),
      epoch: epoch,
    );

    final TcpDataPlaneTransport transport;
    try {
      transport = await TcpBurnClient.connect(host, port);
    } catch (e) {
      _patch(
        (s) => s.copyWith(
          state: TransferState.failed,
          failure: TransferFailure(
            TransferErrorCode.timeout,
            'Could not connect to $host:$port ($e)',
          ),
          statusDetail: 'Connection failed',
        ),
        epoch: epoch,
      );
      return;
    }

    if (_isStale(epoch)) {
      await transport.close();
      return;
    }

    await _runReceiverOnTransport(
      transport: transport,
      sessionId: sessionId,
      expectedPeerPublicKey: expectedPeerPublicKey,
      oobBlePsk: oobBlePsk,
      peerName: peerName,
      peerOs: peerOs,
    );
  }

  Future<void> _runReceiverOnTransport({
    required DataPlaneTransport transport,
    String? sessionId,
    Uint8List? expectedPeerPublicKey,
    Uint8List? oobBlePsk,
    String? peerName,
    PeerOs peerOs = PeerOs.unknown,
  }) async {
    final epoch = _runEpoch;
    if (_disposed || _inFlightTransfer) {
      await transport.close();
      return;
    }

    _inFlightTransfer = true;
    final cancelToken = TransferCancelToken();
    _activeCancel = cancelToken;

    await _startFgs(
      title: 'Receiving CD-R',
      subtitle: 'Connecting to ${peerName ?? "sender"}…',
      progress: 0,
    );
    if (_isStale(epoch)) {
      await transport.close();
      return;
    }

    try {
      final outcome = await _orchestrator.runReceiver(
        transport: transport,
        stagingManager: _stagingManager,
        libraryGateway: _libraryGateway,
        sessionId: sessionId,
        localKeyPair: _localKeyPair,
        expectedPeerPublicKey: expectedPeerPublicKey,
        oobBlePsk: oobBlePsk,
        fallbackPeerName: peerName,
        peerOs: peerOs,
        sessionRepository: _sessionRepo,
        cancelToken: cancelToken,
        onStateChange: (phase) {
          _patch((s) => s.copyWith(state: phase), epoch: epoch);
        },
        onSasReady: (sas) {
          _patch((s) => s.copyWith(sasCode: sas), epoch: epoch);
        },
        onOfferReceived: (pending) async {
          if (_isStale(epoch)) return const OfferDecision.decline();

          // Auto-accept non-duplicate resume or user-enabled Blank CD auto-accept
          // (unless duplicate or iOS unsupported codec requires explicit confirmation).
          final mustPrompt = pending.isDuplicate ||
              (Platform.isIOS && pending.hasIosUnsupportedCodecs);
          if ((pending.isResume || state.autoAcceptReceive) && !mustPrompt) {
            _patch(
              (s) => s.copyWith(
                sessionId: pending.sessionId,
                albumTitle: pending.offer.manifest.albumTitle,
                artistName: pending.offer.manifest.artistName,
                trackCount: pending.offer.manifest.trackCount,
                totalBytes: pending.offer.manifest.totalBytes,
                coverBytes: pending.offer.coverBytes,
                peerName: pending.peerName ?? s.peerName,
                sasCode: pending.sasCode ?? s.sasCode,
                pendingOffer: null,
              ),
              epoch: epoch,
            );
            return const OfferDecision.accept();
          }

          // Assign completer BEFORE emitting state so synchronous listeners
          // calling acceptPendingOffer()/declinePendingOffer() immediately resolve it!
          final completer = Completer<OfferDecision>();
          _pendingOfferDecision = completer;

          _patch(
            (s) => s.copyWith(
              sessionId: pending.sessionId,
              albumTitle: pending.offer.manifest.albumTitle,
              artistName: pending.offer.manifest.artistName,
              trackCount: pending.offer.manifest.trackCount,
              totalBytes: pending.offer.manifest.totalBytes,
              coverBytes: pending.offer.coverBytes,
              peerName: pending.peerName ?? s.peerName,
              sasCode: pending.sasCode ?? s.sasCode,
              pendingOffer: pending,
              statusDetail: pending.isDuplicate
                  ? 'Duplicate album detected — choose how to save'
                  : 'Incoming CD-R ready to accept',
            ),
            epoch: epoch,
          );

          final decision = await completer.future;
          if (identical(_pendingOfferDecision, completer)) {
            _pendingOfferDecision = null;
          }
          _patch((s) => s.copyWith(pendingOffer: null), epoch: epoch);
          return _isStale(epoch) ? const OfferDecision.decline() : decision;
        },
        onProgress: (progress) {
          if (_isStale(epoch)) return;
          _patch(
            (s) => s.copyWith(
              progress: progress,
              resumeFileIndex: progress.currentFileIndex,
            ),
            epoch: epoch,
          );
          unawaited(
            _updateFgs(
              'Track ${progress.currentFileIndex + 1}/${progress.fileCount} • ${progress.percent}%',
              progress.percent,
            ),
          );
        },
      );

      if (_isStale(epoch)) return;

      switch (outcome) {
        case ReceiveCompleted(:final result):
          _patch(
            (s) => s.copyWith(
              state: TransferState.completed,
              sessionId: result.sessionId,
              albumId: result.album.id,
              albumTitle: result.album.title,
              artistName: result.album.artistName,
              completedAlbum: result.album,
              pendingOffer: null,
              sasCode: result.sasCode,
              progress: TransferProgressSnapshot(
                totalBytes: result.manifest.totalBytes,
                transferredBytes: result.manifest.totalBytes,
                currentFileIndex: result.manifest.trackCount - 1,
                fileCount: result.manifest.trackCount,
                currentTrackTitle: result.manifest.tracks.last.title,
              ),
              statusDetail:
                  'Burned & verified ${result.manifest.trackCount} tracks',
            ),
            epoch: epoch,
          );
          await _stopDiscoveryAndHotspot();
        case ReceivePaused(
            :final sessionId,
            :final resumePoint,
            :final bytesTransferred,
            :final reason,
          ):
          _patch(
            (s) => s.copyWith(
              state: TransferState.pausedResumable,
              sessionId: sessionId,
              resumeFileIndex: resumePoint.fileIndex,
              progress: s.progress.copyWith(
                transferredBytes: bytesTransferred,
                currentFileIndex: resumePoint.fileIndex,
                currentFileBytes: resumePoint.byteOffset,
              ),
              pendingOffer: null,
              statusDetail: 'Paused ($reason) — tap Resume to continue',
            ),
            epoch: epoch,
          );
        case ReceiveCancelled(:final reason):
          _patch(
            (s) => s.copyWith(
              state: TransferState.cancelled,
              pendingOffer: null,
              statusDetail: reason,
            ),
            epoch: epoch,
          );
      }
    } on TransferFailedException catch (e) {
      _patch(
        (s) => s.copyWith(
          state: TransferState.failed,
          failure: e.toFailure(),
          pendingOffer: null,
          statusDetail: e.message,
        ),
        epoch: epoch,
      );
    } catch (e) {
      _patch(
        (s) => s.copyWith(
          state: TransferState.failed,
          failure: TransferFailure(TransferErrorCode.internal, e.toString()),
          pendingOffer: null,
          statusDetail: e.toString(),
        ),
        epoch: epoch,
      );
    } finally {
      if (!_isStale(epoch)) {
        _inFlightTransfer = false;
        await _stopFgs();
        await _leaveJoinedHotspot();
        await refreshResumableSessions();
      }
    }
  }

  // -------------------------------------------------------------------------
  // UI Decision & Lifecycle Controls
  // -------------------------------------------------------------------------

  void acceptPendingOffer({
    DuplicatePolicy duplicatePolicy = DuplicatePolicy.keepBoth,
  }) {
    if (_disposed) return;
    final pending = state.pendingOffer;
    final completer = _pendingOfferDecision;
    if (completer != null && !completer.isCompleted) {
      completer.complete(
        OfferDecision.accept(
          duplicatePolicy: duplicatePolicy,
          replaceAlbumId: duplicatePolicy == DuplicatePolicy.replace
              ? pending?.existingDuplicateAlbumId
              : null,
        ),
      );
    }
  }

  void declinePendingOffer() {
    final completer = _pendingOfferDecision;
    if (completer != null && !completer.isCompleted) {
      completer.complete(const OfferDecision.decline());
    }
  }

  Future<void> resumePausedTransfer() async {
    if (_disposed) return;
    final sid = state.sessionId;
    if (sid == null) return;
    if (state.isSending && state.albumId != null) {
      await armSend(state.albumId!, resumeSessionId: sid);
      return;
    }
    if (_lastHost != null && _lastPort != null) {
      await connectTcpReceiver(
        host: _lastHost!,
        port: _lastPort!,
        sessionId: sid,
        expectedPeerPublicKey: _lastPinnedPubKey,
        peerName: state.peerName,
        peerOs: state.peerOs ?? PeerOs.unknown,
        transportLabel: state.transportLabel ?? 'Resume TCP',
      );
      return;
    }
    // Otherwise re-arm discovery so the user can tap the peer or scan QR to resume.
    await armReceive(autoAccept: true);
    if (_disposed) return;
    _patch((s) => s.copyWith(
      sessionId: sid,
      statusDetail: 'Reconnect to sender on Radar or scan QR to resume',
    ));
  }

  Future<void> discardPausedSession([String? sessionId]) async {
    if (_disposed) return;
    final sid = sessionId ?? state.sessionId;
    if (sid != null) {
      await _stagingManager.cleanupSession(sid);
      try {
        await _sessionRepo.updateState(sid, TransferSessionStates.cancelled);
      } catch (_) {}
    }
    if (_disposed) return;
    await refreshResumableSessions();
    if (_disposed) return;
    if (sessionId == null || sessionId == state.sessionId) {
      await resetToIdle();
    }
  }

  Future<void> cancelTransfer() async {
    declinePendingOffer();
    _activeCancel?.cancel('Cancelled by user');
    await _teardownAll(resetState: true);
  }

  Future<void> retryLastAction() async {
    if (_disposed) return;
    if (state.isSending && state.albumId != null) {
      await armSend(state.albumId!);
    } else {
      await armReceive(autoAccept: state.autoAcceptReceive);
    }
  }

  Future<void> resetToIdle() => _teardownAll(resetState: true);

  // -------------------------------------------------------------------------
  // Native BLE Proximity Lock-On, BLE Control Handshake & P2P Byte-Pipe
  // -------------------------------------------------------------------------

  void _attachTransportListeners() {
    final t = _transport;

    _subs.add(
      t.peerDiscovered.listen((peer) {
        if (_disposed) return;
        _peersById[peer.peerId] = peer;
        // Correlate BLE & mDNS peers sharing the same 4-byte sessionNonceHex.
        _correlateSameLanPeers();
        _patch((s) => s.copyWith(
          discoveredPeers: _peersById.values.toList(growable: false),
        ));
      }),
    );

    _subs.add(
      t.peerLost.listen((peerId) {
        if (_disposed) return;
        if (_peersById.remove(peerId) != null) {
          _patch((s) => s.copyWith(
            discoveredPeers: _peersById.values.toList(growable: false),
          ));
        }
      }),
    );

    _subs.add(
      t.proximityLockOn.listen((event) {
        if (_disposed || _inFlightTransfer) return;
        final peer = _peersById[event.peerId];
        _patch((s) => s.copyWith(
          state: TransferState.proximityLockOn,
          proximityTriggerTier: event.triggerTier,
          proximityDistanceMeters: event.distanceMeters,
          peerName: peer?.displayName ?? s.peerName,
          peerOs: peer != null ? _mapTransportOs(peer.os) : s.peerOs,
          statusDetail: event.triggerTier == 'uwb'
              ? 'UWB head-to-head lock-on!'
              : 'Head-to-head lock-on!',
        ));
        if (peer != null) {
          unawaited(_handleProximityLockOn(peer));
        }
      }),
    );

    // Serialize BLE HANDSHAKE / CONTROL messages strictly in FIFO arrival order
    // so CONTROL cannot execute before async deriveBleKeys populates _blePeers.
    _subs.add(
      t.bleControlMessages.listen((event) {
        if (_disposed) return;
        final epoch = _runEpoch;
        _bleQueue = _bleQueue
            .then((_) => _handleBleMessage(event, epoch))
            .catchError((Object _) {});
      }),
    );

    _subs.add(
      t.p2pChannelOpened.listen((event) {
        if (_disposed) return;
        if (state.isSending && !_inFlightTransfer) {
          final peer = _peersById[event.peerId];
          final pipe = PigeonP2pDataPlaneTransport(
            client: _transport,
            channelId: event.channelId,
            peerDescription: peer?.displayName ?? event.peerId,
          );
          unawaited(
            _handleIncomingSenderConnection(
              pipe,
              peerName: peer?.displayName,
              peerOs: peer != null ? _mapTransportOs(peer.os) : PeerOs.unknown,
            ),
          );
        }
      }),
    );

    _subs.add(
      t.nativeErrors.listen((event) {
        _patch((s) => s.copyWith(
          statusDetail: '${event.code}: ${event.message}',
        ));
      }),
    );
  }

  /// Merges `lanHost`/`lanPort`/`sessionId` from an mDNS peer onto a BLE peer
  /// carrying the identical `sessionNonceHex` (Same-LAN confirmation per
  /// `TRANSFER_PROTOCOL.md` §4).
  void _correlateSameLanPeers() {
    final mdnsByNonce = <String, DiscoveredPeer>{};
    for (final p in _peersById.values) {
      if (p.transportHint == TransportHint.mdns &&
          p.sessionNonceHex.isNotEmpty &&
          p.lanHost != null &&
          p.lanPort != null) {
        mdnsByNonce[p.sessionNonceHex] = p;
      }
    }
    for (final entry in _peersById.entries.toList()) {
      final p = entry.value;
      if (p.transportHint == TransportHint.ble && p.lanHost == null) {
        final lanPeer = mdnsByNonce[p.sessionNonceHex];
        if (lanPeer != null) {
          _peersById[entry.key] = DiscoveredPeer(
            peerId: p.peerId,
            displayName: p.displayName,
            os: p.os,
            role: p.role,
            capabilitiesMask: p.capabilitiesMask,
            sessionId: lanPeer.sessionId ?? p.sessionId,
            sessionNonceHex: p.sessionNonceHex,
            transportHint: TransportHint.mdns,
            rssi: p.rssi,
            distanceMeters: p.distanceMeters,
            lanHost: lanPeer.lanHost,
            lanPort: lanPeer.lanPort,
          );
        }
      }
    }
  }

  Future<void> _handleProximityLockOn(DiscoveredPeer peer) async {
    if (_disposed) return;
    // If Same-LAN mDNS already resolved this peer and we're Receiver, jump straight to TCP!
    if (state.isReceiving &&
        peer.lanHost != null &&
        peer.lanHost!.isNotEmpty &&
        peer.lanPort != null &&
        peer.lanPort! > 0) {
      await connectTcpReceiver(
        host: peer.lanHost!,
        port: peer.lanPort!,
        sessionId: peer.sessionId,
        peerName: peer.displayName,
        peerOs: _mapTransportOs(peer.os),
        transportLabel: 'Same Wi-Fi (Head-to-Head)',
      );
      return;
    }
    // Otherwise run BLE GATT handshake to exchange X25519 keys & hotspot/LAN creds.
    await _initiateBleHandshake(peer);
  }

  Future<void> _initiateBleHandshake(DiscoveredPeer peer) async {
    if (_disposed) return;
    final epoch = _runEpoch;
    final pubKey = _localPublicKey;
    if (pubKey == null) return;
    final localRole = state.isSending
        ? BurnRole.sender
        : (state.isReceiving ? BurnRole.receiver : null);
    if (localRole == null) return;

    _patch(
      (s) => s.copyWith(
        state: TransferState.bleHandshake,
        statusDetail: 'Exchanging X25519 keys over BLE…',
      ),
      epoch: epoch,
    );
    try {
      await _transport.connectBlePeer(peer.peerId);
      if (_isStale(epoch)) return;
      final sidBytes = _armedSessionId != null
          ? SessionIdCodec.parseToBytes(_armedSessionId!)
          : SessionIdCodec.zeroBytes;
      final handshakePayload = Uint8List(49);
      handshakePayload[0] = localRole.code;
      handshakePayload.setRange(1, 17, sidBytes);
      handshakePayload.setRange(17, 49, pubKey);
      _bleHandshakeSentTo.add(peer.peerId);
      await _transport.sendBleControlMessage(
        peer.peerId,
        BleControlChannel.handshake,
        handshakePayload,
      );
    } catch (e) {
      _patch(
        (s) => s.copyWith(
          state: TransferState.failed,
          failure: TransferFailure(
            TransferErrorCode.internal,
            'BLE handshake failed: $e',
          ),
        ),
        epoch: epoch,
      );
    }
  }

  Future<void> _handleBleMessage(BleControlEvent event, int epoch) async {
    if (_isStale(epoch)) return;
    final localRole = state.isSending
        ? BurnRole.sender
        : (state.isReceiving ? BurnRole.receiver : null);
    if (localRole == null) return;

    if (event.channel == BleControlChannel.handshake) {
      if (event.payload.length != 49 ||
          _localKeyPair == null ||
          _localPublicKey == null) {
        return;
      }
      final remoteRole = BurnRole.fromCode(event.payload[0]);
      final remoteSidBytes = Uint8List.fromList(event.payload.sublist(1, 17));
      final remotePub = Uint8List.fromList(event.payload.sublist(17, 49));
      // Reject invalid role or same-role collision (Sender<->Sender or Receiver<->Receiver).
      if (remoteRole == null || remoteRole == localRole) return;

      final sidBytes = _armedSessionId != null
          ? SessionIdCodec.parseToBytes(_armedSessionId!)
          : remoteSidBytes;
      if (SessionIdCodec.isAllZero(sidBytes)) return;

      final isSender = localRole == BurnRole.sender;
      final senderPub = isSender ? _localPublicKey! : remotePub;
      final receiverPub = isSender ? remotePub : _localPublicKey!;

      final bleKeys = await _crypto.deriveBleKeys(
        localKeyPair: _localKeyPair!,
        remotePublicKey: remotePub,
        sessionIdBytes: sidBytes,
        senderPublicKey: senderPub,
        receiverPublicKey: receiverPub,
      );
      if (_isStale(epoch)) return;

      final ctx = _BlePeerContext(
        peerId: event.peerId,
        sessionId: SessionIdCodec.toUuidString(sidBytes),
        remotePublicKey: remotePub,
        bleKeys: bleKeys,
        cipher: bleKeys.createControlCipherFor(localRole),
      );
      _blePeers[event.peerId] = ctx;

      // Complete mutual 49-byte HANDSHAKE exchange if we haven't sent ours yet.
      if (!_bleHandshakeSentTo.contains(event.peerId)) {
        _bleHandshakeSentTo.add(event.peerId);
        final reply = Uint8List(49);
        reply[0] = localRole.code;
        reply.setRange(1, 17, sidBytes);
        reply.setRange(17, 49, _localPublicKey!);
        await _transport.sendBleControlMessage(
          event.peerId,
          BleControlChannel.handshake,
          reply,
        );
        if (_isStale(epoch)) return;
      }

      if (isSender) {
        _pendingBleOobContext = ctx;
        // Send encrypted transport endpoint (LAN or off-grid hotspot creds) over CONTROL!
        _patch(
          (s) => s.copyWith(
            state: TransferState.transportNegotiation,
            statusDetail: 'Preparing high-speed Wi-Fi link…',
          ),
          epoch: epoch,
        );
        final server = _tcpServer;
        if (server == null) return;

        final peer = _peersById[event.peerId];
        String? host = await _resolveBestLocalIp();
        if (_isStale(epoch)) return;
        String? ssid;
        String? passphrase;

        final sameLan = peer?.lanHost != null && peer!.lanHost!.isNotEmpty;
        if (!sameLan && Platform.isAndroid) {
          final creds = await enableOffGridHotspotForSend();
          if (_isStale(epoch)) return;
          if (creds != null) {
            host = creds.hostIp;
            ssid = creds.ssid;
            passphrase = creds.passphrase;
          }
        }

        final controlJson = utf8.encode(
          jsonEncode({
            'type': 'transport_creds',
            'session_id': ctx.sessionId,
            'host': host ?? '127.0.0.1',
            'port': server.port,
            'ssid': ssid,
            'passphrase': passphrase,
          }),
        );
        final encrypted = await ctx.cipher.encryptWithAad(
          Uint8List.fromList(utf8.encode(BleControlChannel.control)),
          Uint8List.fromList(controlJson),
        );
        if (_isStale(epoch)) return;
        await _transport.sendBleControlMessage(
          event.peerId,
          BleControlChannel.control,
          encrypted,
        );
      }
      return;
    }

    if (event.channel == BleControlChannel.control) {
      final ctx = _blePeers[event.peerId];
      if (ctx == null) return;
      try {
        final clear = await ctx.cipher.decryptWithAad(
          Uint8List.fromList(utf8.encode(BleControlChannel.control)),
          event.payload,
        );
        if (_isStale(epoch)) return;
        final decoded = jsonDecode(utf8.decode(clear));
        if (decoded is! Map<String, Object?>) return;
        if (decoded['type'] == 'transport_creds' &&
            localRole == BurnRole.receiver) {
          final host = decoded['host'] as String?;
          final port = decoded['port'] as int?;
          final ssid = decoded['ssid'] as String?;
          final passphrase = decoded['passphrase'] as String?;
          if (host == null || port == null || port <= 0) return;

          if (ssid != null && ssid.isNotEmpty && passphrase != null) {
            _patch(
              (s) => s.copyWith(
                state: TransferState.dataPlaneConnecting,
                hotspotSsid: ssid,
                transportLabel: 'Off-Grid Hotspot',
                statusDetail: 'Joining hotspot "$ssid"…',
              ),
              epoch: epoch,
            );
            final joined = await _transport.joinHotspot(ssid, passphrase);
            if (_isStale(epoch)) {
              if (joined) {
                unawaited(
                  _transport.leaveHotspot(ssid).catchError((Object _) {}),
                );
              }
              return;
            }
            if (!joined) {
              _patch(
                (s) => s.copyWith(
                  state: TransferState.failed,
                  failure: const TransferFailure(
                    TransferErrorCode.userCancelled,
                    'Hotspot join declined',
                  ),
                ),
                epoch: epoch,
              );
              return;
            }
            _joinedHotspotSsid = ssid;
          }

          if (_isStale(epoch)) return;
          final peer = _peersById[event.peerId];
          await connectTcpReceiver(
            host: host,
            port: port,
            sessionId: ctx.sessionId,
            expectedPeerPublicKey: ctx.remotePublicKey,
            oobBlePsk: ctx.bleKeys.oobBlePsk,
            peerName: peer?.displayName,
            peerOs: peer != null ? _mapTransportOs(peer.os) : PeerOs.unknown,
            transportLabel: ssid != null ? 'Off-Grid Hotspot' : 'Same Wi-Fi',
          );
        }
      } on AeadAuthenticationException {
        _patch(
          (s) => s.copyWith(
            state: TransferState.failed,
            failure: const TransferFailure(
              TransferErrorCode.authFailed,
              'BLE control channel authentication failed',
            ),
          ),
          epoch: epoch,
        );
      }
    }
  }

  Future<void> _openAndRunP2p(
    DiscoveredPeer peer, {
    required bool isSender,
  }) async {
    if (_disposed) return;
    final epoch = _runEpoch;
    _patch(
      (s) => s.copyWith(
        state: TransferState.dataPlaneConnecting,
        transportLabel: peer.transportHint == TransportHint.multipeer
            ? 'Apple AWDL'
            : 'Android Nearby',
        statusDetail: 'Opening direct P2P link to ${peer.displayName}…',
      ),
      epoch: epoch,
    );
    try {
      final channelId = await _transport.openP2pChannel(peer.peerId);
      if (_isStale(epoch)) {
        unawaited(
          _transport.closeP2pChannel(channelId).catchError((Object _) {}),
        );
        return;
      }
      final pipe = PigeonP2pDataPlaneTransport(
        client: _transport,
        channelId: channelId,
        peerDescription: peer.displayName,
      );
      if (isSender) {
        await _handleIncomingSenderConnection(
          pipe,
          peerName: peer.displayName,
          peerOs: _mapTransportOs(peer.os),
        );
      } else {
        await _runReceiverOnTransport(
          transport: pipe,
          sessionId: peer.sessionId,
          peerName: peer.displayName,
          peerOs: _mapTransportOs(peer.os),
        );
      }
    } catch (e) {
      _patch(
        (s) => s.copyWith(
          state: TransferState.failed,
          failure: TransferFailure(
            TransferErrorCode.internal,
            'P2P channel failed: $e',
          ),
        ),
        epoch: epoch,
      );
    }
  }

  // -------------------------------------------------------------------------
  // Native Discovery, IP Resolution, FGS & Cleanup Helpers
  // -------------------------------------------------------------------------

  Future<void> _startNativeDiscovery({
    required TransportRole role,
    required String deviceName,
    required String? sessionId,
    required Uint8List sessionNonce,
    required int tcpPort,
    int? epoch,
  }) async {
    if (_isStale(epoch)) return;
    try {
      final caps = state.capabilities ?? await refreshCapabilities();
      if (_isStale(epoch)) return;
      final sidHex32 = sessionId != null
          ? SessionIdCodec.toHex32(SessionIdCodec.parseToBytes(sessionId))
          : null;
      await _transport.startDiscovery(
        DiscoveryConfig(
          role: role,
          deviceName: _truncateLabel(deviceName),
          sessionId: sidHex32,
          sessionNonceHex: SessionIdCodec.bytesToHex(sessionNonce),
          capabilitiesMask: caps?.capabilitiesMask ?? 0,
          tcpPort: tcpPort,
          enableBle: caps?.hasBle ?? true,
          enableMdns: true,
          enableUwb: (caps?.hasUwb ?? false) && (caps?.uwbGranted ?? false),
        ),
      );
    } on MissingPluginException {
      // Headless tests / desktop hosts run TCP/QR smoothly without native radio plugin.
    } on PlatformException catch (e) {
      _patch(
        (s) => s.copyWith(statusDetail: 'Discovery note: ${e.message ?? e.code}'),
        epoch: epoch,
      );
    }
  }

  Future<String?> _resolveBestLocalIp() async {
    try {
      final nativeIp = await _transport.getLocalIpAddress();
      if (nativeIp != null && nativeIp.isNotEmpty) return nativeIp;
    } catch (_) {}
    final addrs = await TcpBurnServer.localIpv4Addresses();
    return addrs.isNotEmpty ? addrs.first : null;
  }

  Future<void> _startFgs({
    required String title,
    required String subtitle,
    required int progress,
  }) async {
    try {
      await _transport.startForegroundTransferService(title, subtitle, progress);
      _fgsActive = true;
    } catch (_) {}
  }

  Future<void> _updateFgs(String subtitle, int progress) async {
    if (!_fgsActive) return;
    try {
      await _transport.updateForegroundTransferProgress(subtitle, progress);
    } catch (_) {}
  }

  Future<void> _stopFgs() async {
    if (!_fgsActive) return;
    _fgsActive = false;
    try {
      await _transport.stopForegroundTransferService();
    } catch (_) {}
  }

  Future<void> _leaveJoinedHotspot() async {
    final ssid = _joinedHotspotSsid;
    if (ssid == null) return;
    _joinedHotspotSsid = null;
    try {
      await _transport.leaveHotspot(ssid);
    } catch (_) {}
  }

  Future<void> _stopDiscoveryAndHotspot() async {
    try {
      await _transport.stopDiscovery();
    } catch (_) {}
    if (_activeHotspotSsid != null) {
      _activeHotspotSsid = null;
      try {
        await _transport.stopLocalHotspot();
      } catch (_) {}
    }
    await _leaveJoinedHotspot();
  }

  Future<void> _teardownAll({required bool resetState}) async {
    _runEpoch++;
    declinePendingOffer();
    _activeCancel?.cancel('Session reset');
    _activeCancel = null;
    _inFlightTransfer = false;
    _blePeers.clear();
    _bleHandshakeSentTo.clear();
    _pendingBleOobContext = null;

    await _tcpAcceptSub?.cancel();
    _tcpAcceptSub = null;
    final server = _tcpServer;
    _tcpServer = null;
    if (server != null) {
      await server.close();
    }

    await _stopFgs();
    await _stopDiscoveryAndHotspot();

    if (resetState) {
      _armedOutgoing = null;
      _armedSessionId = null;
      _localKeyPair = null;
      _localPublicKey = null;
      _sessionNonce = null;
      _peersById.clear();
      _patch(
        (s) => BurnSessionState(
          capabilities: s.capabilities,
          permissionStatus: s.permissionStatus,
          resumableSessions: s.resumableSessions,
        ),
      );
    }
  }

  static PeerOs _mapTransportOs(TransportOs os) => switch (os) {
        TransportOs.ios => PeerOs.ios,
        TransportOs.android => PeerOs.android,
        TransportOs.unknown => PeerOs.unknown,
      };

  static String _truncateLabel(String input) {
    final trimmed = input.trim();
    if (trimmed.isEmpty) return 'BurnDrop';
    final bytes = utf8.encode(trimmed);
    if (bytes.length <= 32) return trimmed;
    var end = trimmed.length;
    while (end > 1 && utf8.encode(trimmed.substring(0, end)).length > 32) {
      end--;
    }
    return trimmed.substring(0, end);
  }
}

class _BlePeerContext {
  _BlePeerContext({
    required this.peerId,
    required this.sessionId,
    required this.remotePublicKey,
    required this.bleKeys,
    required this.cipher,
  });

  final String peerId;
  final String sessionId;
  final Uint8List remotePublicKey;
  final DerivedBleKeys bleKeys;
  final SessionAeadCipher cipher;
}
