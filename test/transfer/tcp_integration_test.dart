import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:burn_transport/burn_transport.dart';
import 'package:burndrop/app/providers.dart';
import 'package:burndrop/core/db/app_database.dart';
import 'package:burndrop/core/db/drift_repositories.dart';
import 'package:burndrop/core/models/models.dart';
import 'package:burndrop/core/storage/library_storage.dart';
import 'package:burndrop/features/burn/data/burn_data.dart';
import 'package:burndrop/features/burn/domain/burn_domain.dart';
import 'package:burndrop/features/import/sample_album_generator.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

/// Isolated BurnDrop device environment (Drift DB + sandboxed LibraryStorage).
class _DeviceEnv {
  _DeviceEnv._({
    required this.tempRoot,
    required this.db,
    required this.storage,
    required this.settingsRepo,
    required this.libraryRepo,
    required this.sessionRepo,
    required this.gateway,
    required this.staging,
  });

  final Directory tempRoot;
  final AppDatabase db;
  final LibraryStorage storage;
  final DriftSettingsRepository settingsRepo;
  final DriftLibraryRepository libraryRepo;
  final DriftTransferSessionRepository sessionRepo;
  final DriftBurnLibraryGateway gateway;
  final BurnStagingManager staging;

  static Future<_DeviceEnv> create({
    required String deviceName,
    FreeSpaceProbe? freeSpaceProbe,
  }) async {
    final tempRoot = await Directory.systemTemp.createTemp('burndrop_test_');
    final storage = LibraryStorage(
      libraryRoot: Directory(p.join(tempRoot.path, 'library')),
      incomingRoot: Directory(p.join(tempRoot.path, 'incoming')),
      freeDiskSpaceChecker: (_) async => 10 * 1024 * 1024 * 1024, // 10 GiB
    );
    await storage.ensureRootDirectories();
    final db = AppDatabase.memory();
    final settingsRepo = DriftSettingsRepository(db);
    await settingsRepo.setDeviceDisplayName(deviceName);
    final libraryRepo = DriftLibraryRepository(
      db: db,
      storage: storage,
      settings: settingsRepo,
    );
    final sessionRepo = DriftTransferSessionRepository(db);
    final gateway = DriftBurnLibraryGateway(
      libraryRepository: libraryRepo,
      storage: storage,
    );
    final staging = BurnStagingManager(
      storage: storage,
      freeSpaceProbe: freeSpaceProbe ?? (_) async => 10 * 1024 * 1024 * 1024,
    );
    return _DeviceEnv._(
      tempRoot: tempRoot,
      db: db,
      storage: storage,
      settingsRepo: settingsRepo,
      libraryRepo: libraryRepo,
      sessionRepo: sessionRepo,
      gateway: gateway,
      staging: staging,
    );
  }

  /// Generates the real 4 WAV+PNG sample albums via `@flutter-core`'s generator
  /// and returns the first album (`Analog Drift - Cassette Horizons`, 3 × 1.01 MiB WAV + PNG).
  Future<AlbumDetail> loadFirstSampleAlbum() async {
    final gen = SampleAlbumGenerator(
      libraryRepository: libraryRepo,
      storage: storage,
    );
    await gen.loadSampleAlbums();
    final shelf = await libraryRepo.watchShelf().first;
    final firstAlbum = shelf.first.albums.first;
    return (await libraryRepo.getAlbum(firstAlbum.id))!;
  }

  Future<void> dispose() async {
    await db.close();
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  }
}

/// Minimal paired in-memory [BurnTransportClient] for testing `PigeonP2pDataPlaneTransport`
/// and `BurnController` without platform channels.
class _FakeTransportClient implements BurnTransportClient {
  _FakeTransportClient({this.deviceName = 'Test Pixel'});

  final String deviceName;
  _FakeTransportClient? peer;
  final Map<String, String> _channelToPeerChannel = {};

  final _peerDiscovered = StreamController<DiscoveredPeer>.broadcast();
  final _peerLost = StreamController<String>.broadcast();
  final _proximity = StreamController<ProximityLockOnEvent>.broadcast();
  final _bleControl = StreamController<BleControlEvent>.broadcast();
  final _uwb = StreamController<UwbConfigEvent>.broadcast();
  final _p2pOpened = StreamController<P2pChannelOpenedEvent>.broadcast();
  final _p2pData = StreamController<P2pChannelDataEvent>.broadcast();
  final _p2pClosed = StreamController<P2pChannelClosedEvent>.broadcast();
  final _linkState = StreamController<LinkStateEvent>.broadcast();
  final _errors = StreamController<NativeErrorEvent>.broadcast();
  final _sharedFiles = StreamController<List<String>>.broadcast();

  static void linkPair(_FakeTransportClient a, _FakeTransportClient b) {
    a.peer = b;
    b.peer = a;
  }

  @override
  Stream<DiscoveredPeer> get peerDiscovered => _peerDiscovered.stream;
  @override
  Stream<String> get peerLost => _peerLost.stream;
  @override
  Stream<ProximityLockOnEvent> get proximityLockOn => _proximity.stream;
  @override
  Stream<BleControlEvent> get bleControlMessages => _bleControl.stream;
  @override
  Stream<UwbConfigEvent> get uwbLocalConfigReady => _uwb.stream;
  @override
  Stream<P2pChannelOpenedEvent> get p2pChannelOpened => _p2pOpened.stream;
  @override
  Stream<P2pChannelDataEvent> get p2pChannelData => _p2pData.stream;
  @override
  Stream<P2pChannelClosedEvent> get p2pChannelClosed => _p2pClosed.stream;
  @override
  Stream<LinkStateEvent> get linkStateChanged => _linkState.stream;
  @override
  Stream<NativeErrorEvent> get nativeErrors => _errors.stream;
  @override
  Stream<List<String>> get sharedFilesReceived => _sharedFiles.stream;

  @override
  Future<NativeCapabilities> getCapabilities() async => NativeCapabilities(
        os: TransportOs.android,
        deviceName: deviceName,
        hasBle: true,
        hasBleAdvertising: true,
        hasUwb: false,
        hasWifiDirect: true,
        hasLocalOnlyHotspot: true,
        hasWifiAware: false,
        hasMultipeer: false,
        hasNearbyConnections: true,
        capabilitiesMask: CapabilityBits.nearbyConnections | CapabilityBits.hotspot,
        bluetoothGranted: true,
        uwbGranted: false,
        nearbyWifiGranted: true,
        locationGranted: true,
        notificationsGranted: true,
      );

  @override
  Future<PermissionStatusResult> requestPermissions() async =>
      PermissionStatusResult(
        bluetoothGranted: true,
        uwbGranted: false,
        nearbyWifiGranted: true,
        locationGranted: true,
        notificationsGranted: true,
        permanentlyDenied: false,
      );

  @override
  Future<void> startDiscovery(DiscoveryConfig config) async {}
  @override
  Future<void> stopDiscovery() async {}
  @override
  Future<void> connectBlePeer(String peerId) async {}
  @override
  Future<void> sendBleControlMessage(
    String peerId,
    String channel,
    Uint8List payload,
  ) async {
    final target = peer;
    if (target != null && !target._bleControl.isClosed) {
      target._bleControl.add(
        BleControlEvent(
          peerId: deviceName,
          channel: channel,
          payload: Uint8List.fromList(payload),
        ),
      );
    }
  }

  /// Test helper: injects a BLE control event directly into this client.
  void emitBleControl(String peerId, String channel, Uint8List payload) {
    if (!_bleControl.isClosed) {
      _bleControl.add(
        BleControlEvent(
          peerId: peerId,
          channel: channel,
          payload: Uint8List.fromList(payload),
        ),
      );
    }
  }
  @override
  Future<void> disconnectBlePeer(String peerId) async {}
  @override
  Future<void> startUwbRanging(String peerId, Uint8List peerConfigBytes) async {}
  @override
  Future<void> stopUwbRanging() async {}
  @override
  Future<HotspotCredentials> startLocalHotspot() async => HotspotCredentials(
        ssid: 'BurnDrop_Test',
        passphrase: 'test-password',
        hostIp: '127.0.0.1',
        portHint: 0,
        isWifiDirectFallback: false,
      );
  @override
  Future<void> stopLocalHotspot() async {}
  @override
  Future<bool> joinHotspot(String ssid, String passphrase) async => true;
  @override
  Future<void> leaveHotspot(String ssid) async {}

  @override
  Future<String> openP2pChannel(String peerId) async {
    const chA = 'ch-client';
    const chB = 'ch-server';
    _channelToPeerChannel[chA] = chB;
    peer?._channelToPeerChannel[chB] = chA;
    peer?._p2pOpened.add(const P2pChannelOpenedEvent(channelId: chB, peerId: 'client'));
    return chA;
  }

  @override
  Future<void> writeP2pChannel(String channelId, Uint8List data) async {
    final targetCh = _channelToPeerChannel[channelId];
    if (targetCh != null && peer != null && !peer!._p2pData.isClosed) {
      peer!._p2pData.add(
        P2pChannelDataEvent(channelId: targetCh, data: Uint8List.fromList(data)),
      );
    }
  }

  @override
  Future<void> closeP2pChannel(String channelId) async {
    final targetCh = _channelToPeerChannel.remove(channelId);
    if (targetCh != null && peer != null && !peer!._p2pClosed.isClosed) {
      peer!._p2pClosed.add(
        P2pChannelClosedEvent(channelId: targetCh, reason: null),
      );
    }
  }

  @override
  Future<void> startForegroundTransferService(
    String title,
    String subtitle,
    int progress,
  ) async {}
  @override
  Future<void> updateForegroundTransferProgress(
    String subtitle,
    int progress,
  ) async {}
  @override
  Future<void> stopForegroundTransferService() async {}
  @override
  Future<String?> getLocalIpAddress() async => '127.0.0.1';
  @override
  Future<int> getAvailableStorageBytes(String path) async =>
      10 * 1024 * 1024 * 1024;
  @override
  Future<AudioAnalysisResult> analyzeAudioFile(
    String filePath,
    int bucketCount,
  ) async =>
      AudioAnalysisResult(
        durationMs: 12000,
        sampleRate: 44100,
        channels: 2,
        waveformPeaks: List<double>.filled(bucketCount, 0.5),
      );
  @override
  Future<AudioRenderResult> renderAudioSegment(
    AudioRenderSegmentRequest request,
  ) async =>
      AudioRenderResult(
        outputPath: request.outputPath,
        durationMs: request.endMs - request.startMs,
        fileSizeBytes: 1024,
        mimeType: request.outputFormat == 'wav' ? 'audio/wav' : 'audio/mp4',
      );
  @override
  Future<List<String>> consumePendingSharedFiles() async => const [];

  @override
  Future<void> dispose() async {
    await Future.wait([
      _peerDiscovered.close(),
      _peerLost.close(),
      _proximity.close(),
      _bleControl.close(),
      _uwb.close(),
      _p2pOpened.close(),
      _p2pData.close(),
      _p2pClosed.close(),
      _linkState.close(),
      _errors.close(),
      _sharedFiles.close(),
    ]);
  }
}

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  const uuid = Uuid();

  group('Real localhost TCP album transfer integration tests', () {
    test(
      '1. Full multi-track real WAV+PNG album transfer with AEAD, SAS, SHA-256 & atomic burned_cd commit',
      () async {
        final senderEnv = await _DeviceEnv.create(deviceName: 'Pixel 9 Pro');
        final receiverEnv = await _DeviceEnv.create(deviceName: 'Pixel 8a');
        addTearDown(() async {
          await senderEnv.dispose();
          await receiverEnv.dispose();
        });

        final sourceAlbum = await senderEnv.loadFirstSampleAlbum();
        expect(sourceAlbum.tracks.length, 3);
        expect(sourceAlbum.album.totalBytes, greaterThan(3 * 1024 * 1024));

        final sessionId = uuid.v4();
        final outgoing = await senderEnv.gateway.loadOutgoingAlbum(
          albumId: sourceAlbum.album.id,
          sessionId: sessionId,
          burnedFromName: 'Pixel 9 Pro',
        );

        final server = await TcpBurnServer.bind(
          address: InternetAddress.loopbackIPv4,
        );
        addTearDown(server.close);

        final orchestrator = TransferOrchestrator();
        String? senderSas;
        String? receiverSas;
        final senderProgress = <TransferProgressSnapshot>[];
        final receiverProgress = <TransferProgressSnapshot>[];

        final serverFuture = server.acceptNext().then(
              (conn) => orchestrator.runSender(
                transport: conn,
                outgoing: outgoing,
                sessionId: sessionId,
                sessionRepository: senderEnv.sessionRepo,
                onSasReady: (sas) => senderSas = sas,
                onProgress: senderProgress.add,
              ),
            );

        final clientConn = await TcpBurnClient.connect('127.0.0.1', server.port);
        final clientFuture = orchestrator.runReceiver(
          transport: clientConn,
          stagingManager: receiverEnv.staging,
          libraryGateway: receiverEnv.gateway,
          sessionId: sessionId,
          sessionRepository: receiverEnv.sessionRepo,
          onSasReady: (sas) => receiverSas = sas,
          onProgress: receiverProgress.add,
          onOfferReceived: (pending) async {
            expect(pending.isDuplicate, isFalse);
            expect(pending.isResume, isFalse);
            expect(pending.offer.coverBytes, isNotNull);
            return const OfferDecision.accept();
          },
        );

        final (sendOut, recvOut) = await (serverFuture, clientFuture).wait;

        expect(sendOut, isA<SendCompleted>());
        expect(recvOut, isA<ReceiveCompleted>());

        final sendRes = (sendOut as SendCompleted).result;
        final recvRes = (recvOut as ReceiveCompleted).result;

        // Identical 6-digit SAS derived on both peers.
        expect(senderSas, isNotNull);
        expect(senderSas, receiverSas);
        expect(sendRes.bytesSent, outgoing.manifest.totalBytes);
        expect(senderProgress, isNotEmpty);
        expect(receiverProgress, isNotEmpty);

        // Verify committed album in Receiver's Drift library & filesystem!
        final committed = await receiverEnv.libraryRepo.getAlbum(recvRes.album.id);
        expect(committed, isNotNull);
        expect(committed!.album.sourceType, AlbumSourceType.burnedCd);
        expect(committed.album.burnedFromName, 'Pixel 9 Pro');
        expect(committed.album.burnedAt, isNotNull);
        expect(committed.album.title, sourceAlbum.album.title);
        expect(committed.artist.name, sourceAlbum.artist.name);
        expect(committed.album.contentFingerprint, sourceAlbum.album.contentFingerprint);
        expect(committed.tracks.length, 3);

        // Cover art & every track byte-for-byte identical!
        final srcCover =
            await senderEnv.storage.resolveLibraryFile(sourceAlbum.album.coverPath!).readAsBytes();
        final dstCover =
            await receiverEnv.storage.resolveLibraryFile(committed.album.coverPath!).readAsBytes();
        expect(dstCover, srcCover);

        for (var i = 0; i < 3; i++) {
          final srcTrack = await senderEnv.storage
              .resolveLibraryFile(sourceAlbum.tracks[i].filePath)
              .readAsBytes();
          final dstTrack = await receiverEnv.storage
              .resolveLibraryFile(committed.tracks[i].filePath)
              .readAsBytes();
          expect(dstTrack, srcTrack);
        }

        // Staging dir cleaned up after atomic commit; session marked completed.
        expect(await receiverEnv.staging.sessionDir(sessionId).exists(), isFalse);
        final sessionRow = await receiverEnv.sessionRepo.get(sessionId);
        expect(sessionRow?.state, TransferSessionStates.completed);
      },
    );

    test(
      '2. Mid-transfer abrupt TCP disconnect & exact byte-offset resume without re-sending prior bytes',
      () async {
        final senderEnv = await _DeviceEnv.create(deviceName: 'Sender Pixel');
        final receiverEnv = await _DeviceEnv.create(deviceName: 'Receiver Pixel');
        addTearDown(() async {
          await senderEnv.dispose();
          await receiverEnv.dispose();
        });

        final sourceAlbum = await senderEnv.loadFirstSampleAlbum();
        final sessionId = uuid.v4();
        final outgoing = await senderEnv.gateway.loadOutgoingAlbum(
          albumId: sourceAlbum.album.id,
          sessionId: sessionId,
          burnedFromName: 'Sender Pixel',
        );

        // Smaller chunk/ACK cadence so we reliably cut the socket mid-Track 2.
        final orchestrator = TransferOrchestrator(
          chunkSize: 64 * 1024,
          ackInterval: 128 * 1024,
        );

        final server = await TcpBurnServer.bind(
          address: InternetAddress.loopbackIPv4,
        );
        addTearDown(server.close);

        // --- Attempt 1: abruptly kill socket mid-Track 2 (index 1) ---
        var severed = false;
        TcpDataPlaneTransport? clientConn1;
        final serverFuture1 = server.acceptNext().then(
              (conn) => orchestrator.runSender(
                transport: conn,
                outgoing: outgoing,
                sessionId: sessionId,
                sessionRepository: senderEnv.sessionRepo,
              ),
            );

        clientConn1 = await TcpBurnClient.connect('127.0.0.1', server.port);
        final clientFuture1 = orchestrator.runReceiver(
          transport: clientConn1,
          stagingManager: receiverEnv.staging,
          libraryGateway: receiverEnv.gateway,
          sessionId: sessionId,
          sessionRepository: receiverEnv.sessionRepo,
          onProgress: (p) {
            // Once Track 0 is complete and Track 1 has received >= 256 KiB, sever TCP!
            if (!severed &&
                p.currentFileIndex == 1 &&
                p.currentFileBytes >= 256 * 1024) {
              severed = true;
              unawaited(clientConn1!.destroyAbruptly());
            }
          },
          onOfferReceived: (_) async => const OfferDecision.accept(),
        );

        final (sendOut1, recvOut1) = await (serverFuture1, clientFuture1).wait;
        expect(sendOut1, isA<SendPaused>());
        expect(recvOut1, isA<ReceivePaused>());

        final paused = recvOut1 as ReceivePaused;
        expect(paused.resumePoint.fileIndex, 1);
        expect(paused.resumePoint.byteOffset, greaterThanOrEqualTo(256 * 1024));
        expect(
          paused.resumePoint.byteOffset,
          lessThan(outgoing.manifest.tracks[1].sizeBytes),
        );

        // Staging files preserved and session persisted as pausedResumable.
        final track0Part = receiverEnv.storage.stagedTrackPartFile(sessionId, 0);
        final track1Part = receiverEnv.storage.stagedTrackPartFile(sessionId, 1);
        expect(await track0Part.length(), outgoing.manifest.tracks[0].sizeBytes);
        final stagedTrack1Len = await track1Part.length();
        expect(stagedTrack1Len, greaterThanOrEqualTo(256 * 1024));

        final expectedAlreadyStaged =
            outgoing.manifest.tracks[0].sizeBytes + stagedTrack1Len;
        final expectedRemainingBytes =
            outgoing.manifest.totalBytes - expectedAlreadyStaged;

        final pausedRow = await receiverEnv.sessionRepo.get(sessionId);
        expect(pausedRow?.state, TransferSessionStates.pausedResumable);
        expect((await receiverEnv.sessionRepo.listResumable()).length, 1);

        // --- Attempt 2: reconnect new TCP socket with SAME sessionId -> exact resume! ---
        bool sawIsResumeFlag = false;
        final serverFuture2 = server.acceptNext().then(
              (conn) => orchestrator.runSender(
                transport: conn,
                outgoing: outgoing,
                sessionId: sessionId,
                sessionRepository: senderEnv.sessionRepo,
              ),
            );

        final clientConn2 = await TcpBurnClient.connect('127.0.0.1', server.port);
        final clientFuture2 = orchestrator.runReceiver(
          transport: clientConn2,
          stagingManager: receiverEnv.staging,
          libraryGateway: receiverEnv.gateway,
          sessionId: sessionId,
          sessionRepository: receiverEnv.sessionRepo,
          onOfferReceived: (pending) async {
            sawIsResumeFlag = pending.isResume;
            return const OfferDecision.accept();
          },
        );

        final (sendOut2, recvOut2) = await (serverFuture2, clientFuture2).wait;
        expect(sawIsResumeFlag, isTrue);
        expect(sendOut2, isA<SendCompleted>());
        expect(recvOut2, isA<ReceiveCompleted>());

        // CRITICAL ASSERTION: completed bytes were NEVER re-sent!
        final sendRes2 = (sendOut2 as SendCompleted).result;
        expect(sendRes2.bytesSent, expectedRemainingBytes);
        expect(sendRes2.bytesSent, lessThan(outgoing.manifest.totalBytes));

        // Final committed tracks are 100% byte-identical across the resumed boundary!
        final recvRes2 = (recvOut2 as ReceiveCompleted).result;
        final committed = await receiverEnv.libraryRepo.getAlbum(recvRes2.album.id);
        expect(committed, isNotNull);
        expect(committed!.tracks.length, 3);
        for (var i = 0; i < 3; i++) {
          final srcBytes = await senderEnv.storage
              .resolveLibraryFile(sourceAlbum.tracks[i].filePath)
              .readAsBytes();
          final dstBytes = await receiverEnv.storage
              .resolveLibraryFile(committed.tracks[i].filePath)
              .readAsBytes();
          expect(dstBytes, srcBytes);
        }
      },
    );

    test(
      '3. Edge case resume_file_index == track_count skips streaming (0 bytes sent) and commits cleanly',
      () async {
        final senderEnv = await _DeviceEnv.create(deviceName: 'Sender Pixel');
        final receiverEnv = await _DeviceEnv.create(deviceName: 'Receiver Pixel');
        addTearDown(() async {
          await senderEnv.dispose();
          await receiverEnv.dispose();
        });

        final sourceAlbum = await senderEnv.loadFirstSampleAlbum();
        final sessionId = uuid.v4();
        final outgoing = await senderEnv.gateway.loadOutgoingAlbum(
          albumId: sourceAlbum.album.id,
          sessionId: sessionId,
          burnedFromName: 'Sender Pixel',
        );

        // Pre-populate Receiver staging with ALL 3 verified .part files + cover.
        await receiverEnv.staging.prepareSession(
          sessionId: sessionId,
          manifest: outgoing.manifest,
          coverBytes: outgoing.coverBytes,
        );
        for (var i = 0; i < outgoing.trackFiles.length; i++) {
          final bytes = await outgoing.trackFiles[i].readAsBytes();
          await receiverEnv.storage
              .stagedTrackPartFile(sessionId, i)
              .writeAsBytes(bytes, flush: true);
        }

        final server = await TcpBurnServer.bind(
          address: InternetAddress.loopbackIPv4,
        );
        addTearDown(server.close);
        final orchestrator = TransferOrchestrator();

        final serverFuture = server.acceptNext().then(
              (conn) => orchestrator.runSender(
                transport: conn,
                outgoing: outgoing,
                sessionId: sessionId,
              ),
            );
        final clientConn = await TcpBurnClient.connect('127.0.0.1', server.port);
        final clientFuture = orchestrator.runReceiver(
          transport: clientConn,
          stagingManager: receiverEnv.staging,
          libraryGateway: receiverEnv.gateway,
          sessionId: sessionId,
          onOfferReceived: (_) async => const OfferDecision.accept(),
        );

        final (sendOut, recvOut) = await (serverFuture, clientFuture).wait;
        expect(sendOut, isA<SendCompleted>());
        expect(recvOut, isA<ReceiveCompleted>());
        // ZERO FILE_CHUNK bytes transmitted!
        expect((sendOut as SendCompleted).result.bytesSent, 0);

        final count = await receiverEnv.libraryRepo.watchAlbumCount().first;
        expect(count, 1);
      },
    );

    test(
      '4. Corrupted track bytes rejected by full-file SHA-256 verification with zero corrupt albums committed',
      () async {
        final senderEnv = await _DeviceEnv.create(deviceName: 'Sender Pixel');
        final receiverEnv = await _DeviceEnv.create(deviceName: 'Receiver Pixel');
        addTearDown(() async {
          await senderEnv.dispose();
          await receiverEnv.dispose();
        });

        final sourceAlbum = await senderEnv.loadFirstSampleAlbum();
        final sessionId = uuid.v4();
        final outgoing = await senderEnv.gateway.loadOutgoingAlbum(
          albumId: sourceAlbum.album.id,
          sessionId: sessionId,
          burnedFromName: 'Sender Pixel',
        );

        // Mutate 1 byte in Track 0 AFTER manifest creation (valid length, bad SHA-256).
        final track0File = outgoing.trackFiles[0];
        final corruptBytes = await track0File.readAsBytes();
        corruptBytes[500] ^= 0xFF;
        await track0File.writeAsBytes(corruptBytes, flush: true);

        final server = await TcpBurnServer.bind(
          address: InternetAddress.loopbackIPv4,
        );
        addTearDown(server.close);
        final orchestrator = TransferOrchestrator();

        final serverFuture = server.acceptNext().then(
              (conn) => orchestrator.runSender(
                transport: conn,
                outgoing: outgoing,
                sessionId: sessionId,
                sessionRepository: senderEnv.sessionRepo,
              ),
            );
        final clientConn = await TcpBurnClient.connect('127.0.0.1', server.port);
        final clientFuture = orchestrator.runReceiver(
          transport: clientConn,
          stagingManager: receiverEnv.staging,
          libraryGateway: receiverEnv.gateway,
          sessionId: sessionId,
          sessionRepository: receiverEnv.sessionRepo,
          onOfferReceived: (_) async => const OfferDecision.accept(),
        );

        await Future.wait([
          expectLater(
            clientFuture,
            throwsA(
              isA<TransferFailedException>().having(
                (e) => e.code,
                'code',
                TransferErrorCode.hashMismatch,
              ),
            ),
          ),
          expectLater(
            serverFuture,
            throwsA(
              isA<TransferFailedException>().having(
                (e) => e.code,
                'code',
                TransferErrorCode.hashMismatch,
              ),
            ),
          ),
        ]);

        // Zero albums committed to Receiver's library and corrupt .part deleted!
        expect(await receiverEnv.libraryRepo.watchAlbumCount().first, 0);
        expect(
          await receiverEnv.storage.stagedTrackPartFile(sessionId, 0).exists(),
          isFalse,
        );
      },
    );

    test(
      '5a. Wrong QR/BLE OOB pubS pin rejected immediately with AUTH_FAILED',
      () async {
        final senderEnv = await _DeviceEnv.create(deviceName: 'Sender');
        final receiverEnv = await _DeviceEnv.create(deviceName: 'Receiver');
        addTearDown(() async {
          await senderEnv.dispose();
          await receiverEnv.dispose();
        });

        final sourceAlbum = await senderEnv.loadFirstSampleAlbum();
        final sessionId = uuid.v4();
        final outgoing = await senderEnv.gateway.loadOutgoingAlbum(
          albumId: sourceAlbum.album.id,
          sessionId: sessionId,
          burnedFromName: 'Sender',
        );

        final server = await TcpBurnServer.bind(
          address: InternetAddress.loopbackIPv4,
        );
        addTearDown(server.close);
        final orchestrator = TransferOrchestrator();
        final wrongPinnedPubS = Uint8List.fromList(List.filled(32, 0xAA));

        final serverFuture = server.acceptNext().then(
              (conn) => orchestrator.runSender(
                transport: conn,
                outgoing: outgoing,
                sessionId: sessionId,
              ),
            );
        final clientConn = await TcpBurnClient.connect('127.0.0.1', server.port);
        final clientFuture = orchestrator.runReceiver(
          transport: clientConn,
          stagingManager: receiverEnv.staging,
          libraryGateway: receiverEnv.gateway,
          sessionId: sessionId,
          expectedPeerPublicKey: wrongPinnedPubS,
          onOfferReceived: (_) async => const OfferDecision.accept(),
        );

        await Future.wait([
          expectLater(
            clientFuture,
            throwsA(
              isA<TransferFailedException>().having(
                (e) => e.code,
                'code',
                TransferErrorCode.authFailed,
              ),
            ),
          ),
          // Server sees plaintext pre-handshake ERROR(AUTH_FAILED).
          expectLater(
            serverFuture,
            throwsA(
              isA<TransferFailedException>().having(
                (e) => e.code,
                'code',
                TransferErrorCode.authFailed,
              ),
            ),
          ),
        ]);
      },
    );

    test(
      '5b. Tampered post-HELLO AEAD ciphertext closes immediately with AUTH_FAILED',
      () async {
        final senderEnv = await _DeviceEnv.create(deviceName: 'Sender');
        final receiverEnv = await _DeviceEnv.create(deviceName: 'Receiver');
        addTearDown(() async {
          await senderEnv.dispose();
          await receiverEnv.dispose();
        });

        final sourceAlbum = await senderEnv.loadFirstSampleAlbum();
        final sessionId = uuid.v4();
        final outgoing = await senderEnv.gateway.loadOutgoingAlbum(
          albumId: sourceAlbum.album.id,
          sessionId: sessionId,
          burnedFromName: 'Sender',
        );

        final (clientPipe, serverPipe) = InMemoryDataPlaneTransport.pair();
        var serverWriteCount = 0;
        // Write #1 is plaintext S_HELLO; Write #2 is AEAD ALBUM_OFFER -> flip 1 bit!
        serverPipe.outboundInterceptor = (bytes) {
          serverWriteCount++;
          if (serverWriteCount == 2 && bytes.length > 10) {
            bytes[10] ^= 0x01;
          }
          return bytes;
        };

        final orchestrator = TransferOrchestrator();
        final serverFuture = orchestrator.runSender(
          transport: serverPipe,
          outgoing: outgoing,
          sessionId: sessionId,
        );
        final clientFuture = orchestrator.runReceiver(
          transport: clientPipe,
          stagingManager: receiverEnv.staging,
          libraryGateway: receiverEnv.gateway,
          sessionId: sessionId,
          onOfferReceived: (_) async => const OfferDecision.accept(),
        );

        await expectLater(
          clientFuture,
          throwsA(
            isA<TransferFailedException>().having(
              (e) => e.code,
              'code',
              TransferErrorCode.authFailed,
            ),
          ),
        );
        // Server should see connection drop / failure cleanly without hanging.
        await serverFuture.then<void>((_) {}, onError: (_) {});
      },
    );

    test(
      '6. Duplicate policies (decline, keepBoth, replace), DISK_FULL guard & Pigeon P2P byte-pipe',
      () async {
        final senderEnv = await _DeviceEnv.create(deviceName: 'Sender');
        final receiverEnv = await _DeviceEnv.create(deviceName: 'Receiver');
        addTearDown(() async {
          await senderEnv.dispose();
          await receiverEnv.dispose();
        });

        final sourceAlbum = await senderEnv.loadFirstSampleAlbum();
        final orchestrator = TransferOrchestrator();
        final server = await TcpBurnServer.bind(
          address: InternetAddress.loopbackIPv4,
        );
        addTearDown(server.close);

        Future<(SendOutcome, ReceiveOutcome)> runTransfer({
          required OfferApprovalCallback onOffer,
          BurnStagingManager? customStaging,
        }) async {
          final sid = uuid.v4();
          final out = await senderEnv.gateway.loadOutgoingAlbum(
            albumId: sourceAlbum.album.id,
            sessionId: sid,
            burnedFromName: 'Sender',
          );
          final sf = server.acceptNext().then(
                (c) => orchestrator.runSender(
                  transport: c,
                  outgoing: out,
                  sessionId: sid,
                ),
              );
          final cc = await TcpBurnClient.connect('127.0.0.1', server.port);
          final cf = orchestrator.runReceiver(
            transport: cc,
            stagingManager: customStaging ?? receiverEnv.staging,
            libraryGateway: receiverEnv.gateway,
            sessionId: sid,
            onOfferReceived: onOffer,
          );
          return (sf, cf).wait;
        }

        // (a) Clean decline (`OFFER_ACCEPT` accepted=0).
        final (sDecline, rDecline) = await runTransfer(
          onOffer: (_) async => const OfferDecision.decline(),
        );
        expect(sDecline, isA<SendCancelled>());
        expect(rDecline, isA<ReceiveCancelled>());
        expect(await receiverEnv.libraryRepo.watchAlbumCount().first, 0);

        // (b) First accept -> 1 album on shelf.
        final (_, r1) = await runTransfer(
          onOffer: (_) async => const OfferDecision.accept(),
        );
        final firstId = (r1 as ReceiveCompleted).result.album.id;
        expect(await receiverEnv.libraryRepo.watchAlbumCount().first, 1);

        // (c) Duplicate detected -> Keep Both -> 2 albums on shelf!
        bool sawDuplicate = false;
        await runTransfer(
          onOffer: (pending) async {
            sawDuplicate = pending.isDuplicate;
            return const OfferDecision.accept(
              duplicatePolicy: DuplicatePolicy.keepBoth,
            );
          },
        );
        expect(sawDuplicate, isTrue);
        expect(await receiverEnv.libraryRepo.watchAlbumCount().first, 2);

        // (d) Duplicate -> Replace firstId -> count stays 2 (swapped firstId cleanly).
        final (_, rReplace) = await runTransfer(
          onOffer: (pending) async => OfferDecision.accept(
            duplicatePolicy: DuplicatePolicy.replace,
            replaceAlbumId: firstId,
          ),
        );
        expect((rReplace as ReceiveCompleted).result.replacedAlbumId, firstId);
        expect(await receiverEnv.libraryRepo.getAlbum(firstId), isNull);
        expect(await receiverEnv.libraryRepo.watchAlbumCount().first, 2);

        // (e) Free disk space check rejects with DISK_FULL (< total * 1.15 + 50 MiB).
        final lowSpaceStaging = BurnStagingManager(
          storage: receiverEnv.storage,
          freeSpaceProbe: (_) async => 10 * 1024 * 1024, // only 10 MiB
        );
        final lowSid = uuid.v4();
        final lowOut = await senderEnv.gateway.loadOutgoingAlbum(
          albumId: sourceAlbum.album.id,
          sessionId: lowSid,
          burnedFromName: 'Sender',
        );
        final sfLow = server.acceptNext().then(
              (c) => orchestrator.runSender(
                transport: c,
                outgoing: lowOut,
                sessionId: lowSid,
              ),
            );
        final ccLow = await TcpBurnClient.connect('127.0.0.1', server.port);
        final cfLow = orchestrator.runReceiver(
          transport: ccLow,
          stagingManager: lowSpaceStaging,
          libraryGateway: receiverEnv.gateway,
          sessionId: lowSid,
          onOfferReceived: (_) async => const OfferDecision.accept(),
        );
        await Future.wait([
          expectLater(
            cfLow,
            throwsA(
              isA<TransferFailedException>().having(
                (e) => e.code,
                'code',
                TransferErrorCode.diskFull,
              ),
            ),
          ),
          expectLater(
            sfLow,
            throwsA(
              isA<TransferFailedException>().having(
                (e) => e.code,
                'code',
                TransferErrorCode.diskFull,
              ),
            ),
          ),
        ]);

        // (f) Pigeon P2P byte-pipe end-to-end transfer (Multipeer/Nearby path).
        final fakeClient = _FakeTransportClient(deviceName: 'iPhone Client');
        final fakeServer = _FakeTransportClient(deviceName: 'iPhone Server');
        _FakeTransportClient.linkPair(fakeClient, fakeServer);
        addTearDown(() async {
          await fakeClient.dispose();
          await fakeServer.dispose();
        });

        final p2pSid = uuid.v4();
        final p2pOut = await senderEnv.gateway.loadOutgoingAlbum(
          albumId: sourceAlbum.album.id,
          sessionId: p2pSid,
          burnedFromName: 'iPhone Server',
        );
        final serverOpened = fakeServer.p2pChannelOpened.first;
        final clientChId = await fakeClient.openP2pChannel('server-peer');
        final openedEvent = await serverOpened;

        final p2pClientPipe = PigeonP2pDataPlaneTransport(
          client: fakeClient,
          channelId: clientChId,
          peerDescription: 'iPhone Server',
        );
        final p2pServerPipe = PigeonP2pDataPlaneTransport(
          client: fakeServer,
          channelId: openedEvent.channelId,
          peerDescription: 'iPhone Client',
        );

        final (sP2p, rP2p) = await (
          orchestrator.runSender(
            transport: p2pServerPipe,
            outgoing: p2pOut,
            sessionId: p2pSid,
          ),
          orchestrator.runReceiver(
            transport: p2pClientPipe,
            stagingManager: receiverEnv.staging,
            libraryGateway: receiverEnv.gateway,
            sessionId: p2pSid,
            onOfferReceived: (_) async => const OfferDecision.accept(
              duplicatePolicy: DuplicatePolicy.keepBoth,
            ),
          ),
        ).wait;
        expect(sP2p, isA<SendCompleted>());
        expect(rP2p, isA<ReceiveCompleted>());
      },
    );

    test(
      '7. Riverpod BurnController end-to-end QR Burn Code flow over real localhost TCP',
      () async {
        final senderEnv = await _DeviceEnv.create(deviceName: 'Pixel 9 Pro');
        final receiverEnv = await _DeviceEnv.create(deviceName: 'Pixel 8');
        final senderFake = _FakeTransportClient(deviceName: 'Pixel 9 Pro');
        final receiverFake = _FakeTransportClient(deviceName: 'Pixel 8');
        addTearDown(() async {
          await senderFake.dispose();
          await receiverFake.dispose();
          await senderEnv.dispose();
          await receiverEnv.dispose();
        });

        final sourceAlbum = await senderEnv.loadFirstSampleAlbum();

        final senderContainer = ProviderContainer(
          overrides: [
            appDatabaseProvider.overrideWithValue(senderEnv.db),
            libraryStorageProvider.overrideWithValue(senderEnv.storage),
            burnTransportClientProvider.overrideWithValue(senderFake),
          ],
        );
        final receiverContainer = ProviderContainer(
          overrides: [
            appDatabaseProvider.overrideWithValue(receiverEnv.db),
            libraryStorageProvider.overrideWithValue(receiverEnv.storage),
            burnTransportClientProvider.overrideWithValue(receiverFake),
          ],
        );
        addTearDown(() {
          senderContainer.dispose();
          receiverContainer.dispose();
        });

        final senderCtrl = senderContainer.read(burnControllerProvider.notifier);
        final receiverCtrl =
            receiverContainer.read(burnControllerProvider.notifier);

        // Sender arms real album -> starts TcpBurnServer + emits BURN1:... QR code!
        await senderCtrl.armSend(
          sourceAlbum.album.id,
          bindAddress: InternetAddress.loopbackIPv4,
        );
        final armedState = senderContainer.read(burnControllerProvider);
        expect(armedState.state, TransferState.readyToBurn);
        expect(armedState.qrPayload, isNotNull);
        expect(armedState.qrPayload!.startsWith('BURN1:'), isTrue);

        // Receiver auto-accepts incoming offer once pendingOffer surfaces.
        receiverContainer.listen<BurnSessionState>(
          burnControllerProvider,
          (_, next) {
            if (next.pendingOffer != null) {
              receiverCtrl.acceptPendingOffer();
            }
          },
        );

        // Receiver scans QR string -> pins pubS -> connects TCP -> burns -> commits!
        await receiverCtrl.connectWithQrCode(armedState.qrPayload!);

        // Allow Sender coroutine microtasks to finish BURN_COMPLETE transition.
        final deadline = DateTime.now().add(const Duration(seconds: 5));
        while (senderContainer.read(burnControllerProvider).state !=
                TransferState.completed &&
            DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }

        final finalSender = senderContainer.read(burnControllerProvider);
        final finalReceiver = receiverContainer.read(burnControllerProvider);

        expect(finalSender.state, TransferState.completed);
        expect(finalReceiver.state, TransferState.completed);
        expect(finalReceiver.completedAlbum, isNotNull);
        expect(
          finalReceiver.completedAlbum!.sourceType,
          AlbumSourceType.burnedCd,
        );
        expect(finalReceiver.completedAlbum!.burnedFromName, 'Pixel 9 Pro');
        expect(finalSender.sasCode, finalReceiver.sasCode);
      },
    );

    test(
      '8. Zero-session-id (16x 0x00) direct Radar join adopts Sender armed session cleanly',
      () async {
        final senderEnv = await _DeviceEnv.create(deviceName: 'Armed Sender');
        final receiverEnv = await _DeviceEnv.create(deviceName: 'Radar Receiver');
        addTearDown(() async {
          await senderEnv.dispose();
          await receiverEnv.dispose();
        });

        final sourceAlbum = await senderEnv.loadFirstSampleAlbum();
        final armedSessionId = uuid.v4();
        final outgoing = await senderEnv.gateway.loadOutgoingAlbum(
          albumId: sourceAlbum.album.id,
          sessionId: armedSessionId,
          burnedFromName: 'Armed Sender',
        );

        final server = await TcpBurnServer.bind(
          address: InternetAddress.loopbackIPv4,
        );
        addTearDown(server.close);
        final orchestrator = TransferOrchestrator();

        final serverFuture = server.acceptNext().then(
              (conn) => orchestrator.runSender(
                transport: conn,
                outgoing: outgoing,
                sessionId: armedSessionId,
                allowZeroSessionIdJoin: true,
              ),
            );
        final clientConn = await TcpBurnClient.connect('127.0.0.1', server.port);
        // Receiver passes sessionId: null -> sends 16x 0x00 in C_HELLO!
        final clientFuture = orchestrator.runReceiver(
          transport: clientConn,
          stagingManager: receiverEnv.staging,
          libraryGateway: receiverEnv.gateway,
          sessionId: null,
          onOfferReceived: (pending) async {
            expect(pending.sessionId, armedSessionId);
            return const OfferDecision.accept();
          },
        );

        final (sendOut, recvOut) = await (serverFuture, clientFuture).wait;
        expect(sendOut, isA<SendCompleted>());
        expect(recvOut, isA<ReceiveCompleted>());
        expect((recvOut as ReceiveCompleted).result.sessionId, armedSessionId);
      },
    );

    test(
      '9. ALBUM_OFFER manifest.sessionId mismatch against HELLO.session_id rejected with PROTOCOL_VIOLATION',
      () async {
        final senderEnv = await _DeviceEnv.create(deviceName: 'Bad Sender');
        final receiverEnv = await _DeviceEnv.create(deviceName: 'Strict Receiver');
        addTearDown(() async {
          await senderEnv.dispose();
          await receiverEnv.dispose();
        });

        final sourceAlbum = await senderEnv.loadFirstSampleAlbum();
        final helloSessionId = uuid.v4();
        final mismatchedManifestSessionId = uuid.v4();

        // Manifest carries a DIFFERENT sessionId than the HELLO sessionId!
        final mismatchedOutgoing = await senderEnv.gateway.loadOutgoingAlbum(
          albumId: sourceAlbum.album.id,
          sessionId: mismatchedManifestSessionId,
          burnedFromName: 'Bad Sender',
        );

        final server = await TcpBurnServer.bind(
          address: InternetAddress.loopbackIPv4,
        );
        addTearDown(server.close);
        final orchestrator = TransferOrchestrator();

        final serverFuture = server.acceptNext().then(
              (conn) => orchestrator.runSender(
                transport: conn,
                outgoing: mismatchedOutgoing,
                sessionId: helloSessionId,
              ),
            );
        final clientConn = await TcpBurnClient.connect('127.0.0.1', server.port);
        final clientFuture = orchestrator.runReceiver(
          transport: clientConn,
          stagingManager: receiverEnv.staging,
          libraryGateway: receiverEnv.gateway,
          sessionId: helloSessionId,
          onOfferReceived: (_) async => const OfferDecision.accept(),
        );

        await Future.wait([
          expectLater(
            clientFuture,
            throwsA(
              isA<TransferFailedException>().having(
                (e) => e.code,
                'code',
                TransferErrorCode.protocolViolation,
              ),
            ),
          ),
          expectLater(
            serverFuture,
            throwsA(
              isA<TransferFailedException>().having(
                (e) => e.code,
                'code',
                TransferErrorCode.protocolViolation,
              ),
            ),
          ),
        ]);
        expect(await receiverEnv.libraryRepo.watchAlbumCount().first, 0);
      },
    );

    test(
      '10. BurnController cancel/re-arm epoch isolation & post-dispose safety',
      () async {
        final senderEnv = await _DeviceEnv.create(deviceName: 'Sender');
        final receiverEnv = await _DeviceEnv.create(deviceName: 'Receiver');
        final senderFake = _FakeTransportClient(deviceName: 'Sender');
        final receiverFake = _FakeTransportClient(deviceName: 'Receiver');
        addTearDown(() async {
          await senderFake.dispose();
          await receiverFake.dispose();
          await senderEnv.dispose();
          await receiverEnv.dispose();
        });

        final sourceAlbum = await senderEnv.loadFirstSampleAlbum();

        final senderContainer = ProviderContainer(
          overrides: [
            appDatabaseProvider.overrideWithValue(senderEnv.db),
            libraryStorageProvider.overrideWithValue(senderEnv.storage),
            burnTransportClientProvider.overrideWithValue(senderFake),
          ],
        );
        final receiverContainer = ProviderContainer(
          overrides: [
            appDatabaseProvider.overrideWithValue(receiverEnv.db),
            libraryStorageProvider.overrideWithValue(receiverEnv.storage),
            burnTransportClientProvider.overrideWithValue(receiverFake),
          ],
        );
        addTearDown(() {
          senderContainer.dispose();
        });

        final senderCtrl = senderContainer.read(burnControllerProvider.notifier);
        final receiverCtrl =
            receiverContainer.read(burnControllerProvider.notifier);

        await senderCtrl.armSend(
          sourceAlbum.album.id,
          bindAddress: InternetAddress.loopbackIPv4,
        );
        final qr = senderContainer.read(burnControllerProvider).qrPayload!;

        // Connect receiver and wait until pendingOffer arrives (holding transfer open).
        final offerReady = Completer<void>();
        receiverContainer.listen<BurnSessionState>(
          burnControllerProvider,
          (_, next) {
            if (next.pendingOffer != null && !offerReady.isCompleted) {
              offerReady.complete();
            }
          },
        );
        final connectFuture = receiverCtrl.connectWithQrCode(qr);
        await offerReady.future.timeout(const Duration(seconds: 5));

        // Cancel and immediately re-arm receiver; stale unwinding connectFuture
        // MUST NOT overwrite the fresh `readyToReceive` state with `cancelled`!
        await receiverCtrl.cancelTransfer();
        expect(
          receiverContainer.read(burnControllerProvider).state,
          TransferState.idle,
        );
        await receiverCtrl.armReceive();
        await connectFuture;
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(
          receiverContainer.read(burnControllerProvider).state,
          TransferState.readyToReceive,
        );

        // Dispose container while another transfer is in-flight -> zero exceptions!
        await senderCtrl.armSend(
          sourceAlbum.album.id,
          bindAddress: InternetAddress.loopbackIPv4,
        );
        final qr2 = senderContainer.read(burnControllerProvider).qrPayload!;
        final connectFuture2 = receiverCtrl.connectWithQrCode(qr2);
        await Future<void>.delayed(const Duration(milliseconds: 30));
        receiverContainer.dispose();
        await connectFuture2;
      },
    );

    test(
      '11. Serialized BLE HANDSHAKE->CONTROL race protection & same-role BLE rejection',
      () async {
        final senderEnv = await _DeviceEnv.create(deviceName: 'BLE Sender');
        final receiverEnv = await _DeviceEnv.create(deviceName: 'BLE Receiver');
        final senderFake = _FakeTransportClient(deviceName: 'BLE Sender');
        final receiverFake = _FakeTransportClient(deviceName: 'BLE Receiver');
        _FakeTransportClient.linkPair(senderFake, receiverFake);
        addTearDown(() async {
          await senderFake.dispose();
          await receiverFake.dispose();
          await senderEnv.dispose();
          await receiverEnv.dispose();
        });

        final sourceAlbum = await senderEnv.loadFirstSampleAlbum();

        final senderContainer = ProviderContainer(
          overrides: [
            appDatabaseProvider.overrideWithValue(senderEnv.db),
            libraryStorageProvider.overrideWithValue(senderEnv.storage),
            burnTransportClientProvider.overrideWithValue(senderFake),
          ],
        );
        final receiverContainer = ProviderContainer(
          overrides: [
            appDatabaseProvider.overrideWithValue(receiverEnv.db),
            libraryStorageProvider.overrideWithValue(receiverEnv.storage),
            burnTransportClientProvider.overrideWithValue(receiverFake),
          ],
        );
        addTearDown(() {
          senderContainer.dispose();
          receiverContainer.dispose();
        });

        final senderCtrl = senderContainer.read(burnControllerProvider.notifier);
        final receiverCtrl =
            receiverContainer.read(burnControllerProvider.notifier);

        await senderCtrl.armSend(
          sourceAlbum.album.id,
          bindAddress: InternetAddress.loopbackIPv4,
        );
        await receiverCtrl.armReceive(autoAccept: true);

        // 1. Same-role BLE HANDSHAKE (Sender receives BurnRole.sender) MUST be ignored.
        final bogusSenderHandshake = Uint8List(49)
          ..[0] = BurnRole.sender.code
          ..setRange(1, 17, List.filled(16, 1))
          ..setRange(17, 49, List.filled(32, 2));
        senderFake.emitBleControl(
          'other-sender',
          BleControlChannel.handshake,
          bogusSenderHandshake,
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(
          senderContainer.read(burnControllerProvider).state,
          TransferState.readyToBurn,
        );

        // 2. Full BLE HANDSHAKE + immediate back-to-back encrypted CONTROL
        // (simulating Receiver tapping BLE peer -> Sender replies HANDSHAKE then
        // immediately emits CONTROL without pausing -> Receiver serializes both
        // on _bleQueue, derives oob_ble_psk, connects TCP, and finishes burn!).
        final blePeerOnReceiver = DiscoveredPeer(
          peerId: 'BLE Sender',
          displayName: 'BLE Sender',
          os: TransportOs.android,
          role: TransportRole.send,
          capabilitiesMask: CapabilityBits.hotspot,
          sessionNonceHex: 'aabbccdd',
          transportHint: TransportHint.ble,
        );
        await receiverCtrl.selectPeer(blePeerOnReceiver);

        final deadline = DateTime.now().add(const Duration(seconds: 10));
        while ((receiverContainer.read(burnControllerProvider).state !=
                    TransferState.completed ||
                senderContainer.read(burnControllerProvider).state !=
                    TransferState.completed) &&
            DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 30));
        }

        expect(
          senderContainer.read(burnControllerProvider).state,
          TransferState.completed,
        );
        expect(
          receiverContainer.read(burnControllerProvider).state,
          TransferState.completed,
        );
        expect(
          receiverContainer.read(burnControllerProvider).completedAlbum,
          isNotNull,
        );
      },
    );
  });
}
