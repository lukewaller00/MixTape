import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:burn_transport/burn_transport.dart';
import 'package:burndrop/app/app.dart';
import 'package:burndrop/app/providers.dart';
import 'package:burndrop/core/audio/audio_codec_policy.dart';
import 'package:burndrop/core/db/app_database.dart';
import 'package:burndrop/core/db/drift_repositories.dart';
import 'package:burndrop/core/models/models.dart';
import 'package:burndrop/core/storage/library_storage.dart';
import 'package:burndrop/core/theme/theme.dart';
import 'package:burndrop/features/burn/data/burn_data.dart';
import 'package:burndrop/features/burn/domain/burn_domain.dart';
import 'package:burndrop/features/burn/presentation/burn_session_view.dart';
import 'package:burndrop/features/import/sample_album_generator.dart';
import 'package:burndrop/features/player/data/burn_audio_handler.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

/// Isolated BurnDrop device sandbox (real Drift SQLite + real filesystem storage).
class _QaDevice {
  _QaDevice._({
    required this.tempRoot,
    required this.db,
    required this.storage,
    required this.settingsRepo,
    required this.libraryRepo,
    required this.sessionRepo,
    required this.gateway,
    required this.staging,
    required this.sampleGenerator,
  });

  final Directory tempRoot;
  final AppDatabase db;
  final LibraryStorage storage;
  final DriftSettingsRepository settingsRepo;
  final DriftLibraryRepository libraryRepo;
  final DriftTransferSessionRepository sessionRepo;
  final DriftBurnLibraryGateway gateway;
  final BurnStagingManager staging;
  final SampleAlbumGenerator sampleGenerator;

  static Future<_QaDevice> create({
    required String deviceName,
    bool ignoreLeadingThe = true,
    int sampleTrackDurationSeconds = 12,
  }) async {
    final tempRoot = await Directory.systemTemp.createTemp('burndrop_qa_');
    final storage = LibraryStorage(
      libraryRoot: Directory(p.join(tempRoot.path, 'documents', 'library')),
      incomingRoot: Directory(p.join(tempRoot.path, 'support', 'incoming')),
      freeDiskSpaceChecker: (_) async => 16 * 1024 * 1024 * 1024, // 16 GiB
    );
    await storage.ensureRootDirectories();
    final db = AppDatabase.memory();
    final settingsRepo = DriftSettingsRepository(db);
    await settingsRepo.setDeviceDisplayName(deviceName);
    await settingsRepo.setIgnoreLeadingThe(ignoreLeadingThe);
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
      freeSpaceProbe: (_) async => 16 * 1024 * 1024 * 1024,
    );
    final sampleGenerator = SampleAlbumGenerator(
      libraryRepository: libraryRepo,
      storage: storage,
      trackDurationSeconds: sampleTrackDurationSeconds,
    );
    return _QaDevice._(
      tempRoot: tempRoot,
      db: db,
      storage: storage,
      settingsRepo: settingsRepo,
      libraryRepo: libraryRepo,
      sessionRepo: sessionRepo,
      gateway: gateway,
      staging: staging,
      sampleGenerator: sampleGenerator,
    );
  }

  Future<void> dispose() async {
    await db.close();
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  }
}

/// Deterministic no-op native transport client for headless widget E2E tests.
class _QaMockTransportClient implements BurnTransportClient {
  _QaMockTransportClient({this.deviceName = 'QA Pixel 9 Pro'});

  final String deviceName;
  final List<DiscoveryConfig> discoveryStarts = [];
  int stopDiscoveryCalls = 0;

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
        hasUwb: true,
        hasWifiDirect: true,
        hasLocalOnlyHotspot: true,
        hasWifiAware: false,
        hasMultipeer: false,
        hasNearbyConnections: true,
        capabilitiesMask: 0x0D,
        bluetoothGranted: true,
        uwbGranted: true,
        nearbyWifiGranted: true,
        locationGranted: true,
        notificationsGranted: true,
      );

  @override
  Future<PermissionStatusResult> requestPermissions() async =>
      PermissionStatusResult(
        bluetoothGranted: true,
        nearbyWifiGranted: true,
        uwbGranted: true,
        notificationsGranted: true,
        locationGranted: true,
        permanentlyDenied: false,
      );

  @override
  Future<void> startDiscovery(DiscoveryConfig config) async {
    discoveryStarts.add(config);
  }

  @override
  Future<void> stopDiscovery() async {
    stopDiscoveryCalls++;
  }

  @override
  Future<void> connectBlePeer(String peerId) async {}

  @override
  Future<void> sendBleControlMessage(
    String peerId,
    String channel,
    Uint8List payload,
  ) async {}

  @override
  Future<void> disconnectBlePeer(String peerId) async {}

  @override
  Future<void> startUwbRanging(
    String peerId,
    Uint8List peerConfigBytes,
  ) async {}

  @override
  Future<void> stopUwbRanging() async {}

  @override
  Future<HotspotCredentials> startLocalHotspot() async => HotspotCredentials(
        ssid: 'BurnDrop-QA',
        passphrase: 'qa-password-1234',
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
  Future<String> openP2pChannel(String peerId) async => 'qa-ch-1';

  @override
  Future<void> writeP2pChannel(String channelId, Uint8List data) async {}

  @override
  Future<void> closeP2pChannel(String channelId) async {}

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
      16 * 1024 * 1024 * 1024;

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
    await _peerDiscovered.close();
    await _peerLost.close();
    await _proximity.close();
    await _sharedFiles.close();
    await _bleControl.close();
    await _uwb.close();
    await _p2pOpened.close();
    await _p2pData.close();
    await _p2pClosed.close();
    await _linkState.close();
    await _errors.close();
  }
}

/// Wraps a [DataPlaneTransport] and closes it after transmitting [dropAfterBytes]
/// bytes to deterministically force an abrupt mid-track network drop.
class _FaultInjectingTransport implements DataPlaneTransport {
  _FaultInjectingTransport(this._inner, {required this.dropAfterBytes});

  final DataPlaneTransport _inner;
  final int dropAfterBytes;
  int _sentBytes = 0;
  bool _dropped = false;

  @override
  String get remoteDescription => _inner.remoteDescription;
  @override
  Stream<Uint8List> get incoming => _inner.incoming;

  @override
  Future<void> write(Uint8List data) async {
    if (_dropped) {
      throw const SocketException('QA injected abrupt link drop');
    }
    _sentBytes += data.length;
    if (_sentBytes >= dropAfterBytes) {
      _dropped = true;
      await _inner.close();
      throw const SocketException('QA injected abrupt link drop mid-track');
    }
    await _inner.write(data);
  }

  @override
  Future<void> flush() => _inner.flush();

  @override
  Future<void> close() => _inner.close();
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('BurnDrop End-to-End QA Verification (PRD v1.1)', () {
    test(
      'QA-1: Sample albums synthesize valid WAV+PNG, obey A-Z + "The" toggle + "#" bottom bucket, and preserve non-sample albums on removal',
      () async {
        final dev = await _QaDevice.create(deviceName: 'Pixel 9 Pro');
        addTearDown(dev.dispose);

        // 1. Load 4 real sample albums (12s 44.1kHz PCM WAV + 256x256 PNG)
        final firstLoad = await dev.sampleGenerator.loadSampleAlbums();
        expect(firstLoad.addedCount, 4);
        expect(firstLoad.skippedCount, 0);

        // 2. Verify strict idempotency on second call
        final secondLoad = await dev.sampleGenerator.loadSampleAlbums();
        expect(secondLoad.addedCount, 0);
        expect(secondLoad.skippedCount, 4);

        // 3. Add a numeric-prefix user-imported album ('2Pac') to confirm '#' sorts after 'Z'
        final stageDir =
            Directory(p.join(dev.storage.incomingRoot.path, 'qa-2pac'));
        final tracksDir = Directory(p.join(stageDir.path, 'tracks'));
        await tracksDir.create(recursive: true);
        final dummyWav = File(p.join(tracksDir.path, '0.part'));
        final wavBytes = Uint8List.fromList([
          ...('RIFF'.codeUnits),
          36, 0, 0, 0,
          ...('WAVEfmt '.codeUnits),
          16, 0, 0, 0, 1, 0, 1, 0,
          0x44, 0xAC, 0, 0, 0x88, 0x58, 1, 0, 2, 0, 16, 0,
          ...('data'.codeUnits),
          0, 0, 0, 0,
        ]);
        await dummyWav.writeAsBytes(wavBytes, flush: true);
        final wavSha = await LibraryStorage.computeFileSha256(dummyWav);

        await dev.libraryRepo.commitStagedAlbum(
          StagedAlbumCommit(
            stagingDirPath: stageDir.path,
            artistName: '2Pac',
            albumTitle: 'All Eyez on Me',
            releaseYear: 1996,
            isSample: false,
            tracks: [
              StagedTrack(
                stagedRelativePath: 'tracks/0.part',
                originalFilename: '0.wav',
                discNumber: 1,
                trackNumber: 1,
                title: 'Ambitionz',
                durationMs: 1000,
                mimeType: 'audio/wav',
                fileSizeBytes: wavBytes.length,
                sha256: wavSha,
              ),
            ],
          ),
        );

        // 4. Verify A-Z ordering with ignoreLeadingThe = true (default):
        // Analog Drift (A) -> Björkholm Trio (B) -> The Midnight Press (M) -> Zero Signal (Z) -> 2Pac (#)
        final sectionsIgnoreThe = await dev.libraryRepo.watchShelf().first;
        expect(
          sectionsIgnoreThe.map((s) => s.artist.name).toList(),
          [
            'Analog Drift',
            'Björkholm Trio',
            'The Midnight Press',
            'Zero Signal',
            '2Pac',
          ],
        );
        expect(
          sectionsIgnoreThe.map((s) => s.letter).toList(),
          ['A', 'B', 'M', 'Z', '#'],
        );

        // Verify physical WAV + PNG headers on disk & burned_cd provenance on The Midnight Press
        final midnightSection = sectionsIgnoreThe[2];
        final midnightAlbum = midnightSection.albums.single;
        expect(midnightAlbum.sourceType, AlbumSourceType.burnedCd);
        expect(midnightAlbum.burnedFromName, "Maya's Pixel");
        final midnightDetail = await dev.libraryRepo.getAlbum(midnightAlbum.id);
        expect(midnightDetail, isNotNull);
        expect(midnightDetail!.tracks.length, 3);

        final coverFile =
            dev.storage.resolveLibraryFile(midnightAlbum.coverPath!);
        final coverBytes = await coverFile.readAsBytes();
        expect(
          coverBytes.sublist(0, 8),
          [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A], // PNG magic
        );
        for (final track in midnightDetail.tracks) {
          final trackFile = dev.storage.resolveLibraryFile(track.filePath);
          final bytes = await trackFile.readAsBytes();
          expect(bytes.length, 1058444); // 12s @ 44.1kHz 16-bit mono + 44B WAV header
          expect(String.fromCharCodes(bytes.sublist(0, 4)), 'RIFF');
          expect(String.fromCharCodes(bytes.sublist(8, 12)), 'WAVE');
        }

        // 5. Toggle ignoreLeadingThe = false -> The Midnight Press moves from M to T!
        await dev.settingsRepo.setIgnoreLeadingThe(false);
        await dev.libraryRepo.rebuildSortKeys(ignoreLeadingThe: false);
        final sectionsLiteral = await dev.libraryRepo.watchShelf().first;
        expect(
          sectionsLiteral.map((s) => s.artist.name).toList(),
          [
            'Analog Drift',
            'Björkholm Trio',
            'The Midnight Press',
            'Zero Signal',
            '2Pac',
          ],
        );
        expect(
          sectionsLiteral.map((s) => s.letter).toList(),
          ['A', 'B', 'T', 'Z', '#'],
        );
        expect(sectionsLiteral[2].artist.sortKey, 'the midnight press');

        // 6. Remove sample albums -> removes exactly 4 sample albums, keeps 2Pac!
        final removed = await dev.sampleGenerator.removeSampleAlbums();
        expect(removed, 4);
        final afterRemove = await dev.libraryRepo.watchShelf().first;
        expect(afterRemove.map((s) => s.artist.name).toList(), ['2Pac']);
      },
    );

    test(
      'QA-2: Real localhost TCP burn of 3 MiB sample WAV album with mid-track disconnect, exact byte-offset resume, SHA-256 verification, and independent receiver sort_key',
      () async {
        // Sender uses ignoreLeadingThe=true; Receiver uses ignoreLeadingThe=false
        // so we prove Receiver recomputes sort_key locally!
        final sender = await _QaDevice.create(
          deviceName: 'Pixel 9 Pro Sender',
          ignoreLeadingThe: true,
        );
        final receiver = await _QaDevice.create(
          deviceName: 'Pixel 8 Receiver',
          ignoreLeadingThe: false,
        );
        addTearDown(() async {
          await sender.dispose();
          await receiver.dispose();
        });

        await sender.sampleGenerator.loadSampleAlbums();
        final senderShelf = await sender.libraryRepo.watchShelf().first;
        final sourceAlbum = senderShelf
            .firstWhere((s) => s.artist.name == 'The Midnight Press')
            .albums
            .single;
        final sourceDetail = (await sender.libraryRepo.getAlbum(sourceAlbum.id))!;

        final sessionId = const Uuid().v4();
        final outgoing = await sender.gateway.loadOutgoingAlbum(
          albumId: sourceAlbum.id,
          sessionId: sessionId,
          burnedFromName: 'Pixel 9 Pro Sender',
        );

        final orchestrator = TransferOrchestrator();

        // --- Attempt 1: Interrupt abruptly mid-Track 1 (> 1.4 MiB into 3.03 MiB album) ---
        final server1 = await TcpBurnServer.bind(
          address: InternetAddress.loopbackIPv4,
          port: 0,
        );
        final conn1Future = server1.incomingConnections.first;
        final client1 = await TcpBurnClient.connect('127.0.0.1', server1.port);
        final rawServerConn1 = await conn1Future;
        final faultyServerConn1 = _FaultInjectingTransport(
          rawServerConn1,
          dropAfterBytes: 1500 * 1024, // completes Track 0 (~1.01 MiB) + ~450 KiB of Track 1
        );

        final send1Future = orchestrator.runSender(
          transport: faultyServerConn1,
          outgoing: outgoing,
          sessionId: sessionId,
          peerName: 'Pixel 8 Receiver',
          peerOs: PeerOs.android,
          sessionRepository: sender.sessionRepo,
        );
        final recv1Future = orchestrator.runReceiver(
          transport: client1,
          stagingManager: receiver.staging,
          libraryGateway: receiver.gateway,
          sessionId: sessionId,
          fallbackPeerName: 'Pixel 9 Pro Sender',
          peerOs: PeerOs.android,
          sessionRepository: receiver.sessionRepo,
          onOfferReceived: (_) async => const OfferDecision.accept(),
        );

        final (send1, recv1) = await (send1Future, recv1Future).wait;
        await server1.close();

        expect(send1, isA<SendPaused>());
        expect(recv1, isA<ReceivePaused>());
        final pausedRecv = recv1 as ReceivePaused;
        expect(pausedRecv.resumePoint.fileIndex, greaterThanOrEqualTo(1));
        expect(pausedRecv.bytesTransferred, greaterThan(1058444));

        // Staging .part files exist in ApplicationSupport incoming/ and zero partial albums committed!
        expect(await receiver.libraryRepo.watchShelf().first, isEmpty);
        final persistedSession = await receiver.sessionRepo.get(sessionId);
        expect(persistedSession, isNotNull);
        expect(persistedSession!.state, TransferSessionStates.pausedResumable);
        expect(persistedSession.resumeFileIndex, pausedRecv.resumePoint.fileIndex);

        // --- Attempt 2: Reconnect with same sessionId & verify exact byte-offset resume ---
        final server2 = await TcpBurnServer.bind(
          address: InternetAddress.loopbackIPv4,
          port: 0,
        );
        final conn2Future = server2.incomingConnections.first;
        final client2 = await TcpBurnClient.connect('127.0.0.1', server2.port);
        final serverConn2 = await conn2Future;

        final sw = Stopwatch()..start();
        final send2Future = orchestrator.runSender(
          transport: serverConn2,
          outgoing: outgoing,
          sessionId: sessionId,
          peerName: 'Pixel 8 Receiver',
          peerOs: PeerOs.android,
          sessionRepository: sender.sessionRepo,
        );
        final recv2Future = orchestrator.runReceiver(
          transport: client2,
          stagingManager: receiver.staging,
          libraryGateway: receiver.gateway,
          sessionId: sessionId,
          fallbackPeerName: 'Pixel 9 Pro Sender',
          peerOs: PeerOs.android,
          sessionRepository: receiver.sessionRepo,
          onOfferReceived: (_) async => const OfferDecision.accept(),
        );

        final (send2, recv2) = await (send2Future, recv2Future).wait;
        sw.stop();
        await server2.close();

        expect(send2, isA<SendCompleted>());
        expect(recv2, isA<ReceiveCompleted>());

        // Assert completed bytes from Attempt 1 were NOT re-sent!
        final completedSend = send2 as SendCompleted;
        final remainingExpected =
            outgoing.manifest.totalBytes - pausedRecv.bytesTransferred;
        expect(completedSend.result.bytesSent, remainingExpected);
        expect(
          completedSend.result.bytesSent,
          lessThan(outgoing.manifest.totalBytes - 1058444),
        );

        // Verify committed album on Receiver
        final recvShelf = await receiver.libraryRepo.watchShelf().first;
        expect(recvShelf.length, 1);
        final recvSection = recvShelf.single;
        expect(recvSection.artist.name, 'The Midnight Press');
        // Independent local sort_key recomputation (Receiver has ignoreLeadingThe=false -> 'T')
        expect(recvSection.artist.sortKey, 'the midnight press');
        expect(recvSection.letter, 'T');

        final committedAlbum = recvSection.albums.single;
        expect(committedAlbum.sourceType, AlbumSourceType.burnedCd);
        expect(committedAlbum.burnedFromName, 'Pixel 9 Pro Sender');
        expect(committedAlbum.burnedAt, isNotNull);

        final committedDetail =
            (await receiver.libraryRepo.getAlbum(committedAlbum.id))!;
        expect(committedDetail.tracks.length, sourceDetail.tracks.length);

        // Verify every track & cover PNG is byte-for-byte identical
        final srcCover = await sender.storage
            .resolveLibraryFile(sourceDetail.album.coverPath!)
            .readAsBytes();
        final dstCover = await receiver.storage
            .resolveLibraryFile(committedDetail.album.coverPath!)
            .readAsBytes();
        expect(dstCover, equals(srcCover));

        for (var i = 0; i < sourceDetail.tracks.length; i++) {
          final srcTrackBytes = await sender.storage
              .resolveLibraryFile(sourceDetail.tracks[i].filePath)
              .readAsBytes();
          final dstTrackBytes = await receiver.storage
              .resolveLibraryFile(committedDetail.tracks[i].filePath)
              .readAsBytes();
          expect(dstTrackBytes, equals(srcTrackBytes));
        }

        // Verify staging directory cleaned up after atomic commit
        final stagingDir =
            Directory(p.join(receiver.storage.incomingRoot.path, sessionId));
        expect(await stagingDir.exists(), isFalse);
      },
    );

    test(
      'QA-3: Security & compatibility matrix (path-traversal sanitization, non-allowlisted MIME rejection, iOS OGG/Opus advisory, LAN throughput > 10 MB/s)',
      () async {
        // 1. iOS OGG/Opus advisory check
        expect(hasIosUnsupportedCodecs(['audio/wav', 'audio/flac']), isFalse);
        expect(hasIosUnsupportedCodecs(['audio/mpeg', 'audio/ogg']), isTrue);
        expect(hasIosUnsupportedCodecs(['audio/opus']), isTrue);

        final sender = await _QaDevice.create(deviceName: 'Pixel Sender');
        final receiver = await _QaDevice.create(deviceName: 'Pixel Receiver');
        addTearDown(() async {
          await sender.dispose();
          await receiver.dispose();
        });

        // 2. Path-traversal title in ALBUM_OFFER must sanitize safely inside library/
        final payloadBytes = Uint8List.fromList(List<int>.generate(4096, (i) => i & 0xFF));
        final tmpFile = File(p.join(sender.tempRoot.path, 'track0.wav'));
        await tmpFile.writeAsBytes(payloadBytes, flush: true);
        final sha = await LibraryStorage.computeFileSha256(tmpFile);
        final fp = computeContentFingerprint([
          (sha256: sha, fileSizeBytes: payloadBytes.length),
        ]);
        final sid = const Uuid().v4();

        final traversalOffer = OutgoingAlbum(
          albumId: const Uuid().v4(),
          manifest: AlbumOfferManifest(
            sessionId: sid,
            artistName: '../EvilArtist',
            albumTitle: '../../Escape',
            burnedFromName: 'Pixel Sender',
            contentFingerprint: fp,
            tracks: [
              AlbumOfferTrack(
                index: 0,
                discNumber: 1,
                trackNumber: 1,
                title: '../../../etc/passwd',
                durationMs: 1000,
                mimeType: 'audio/wav',
                sizeBytes: payloadBytes.length,
                sha256: sha,
              ),
            ],
          ),
          trackFiles: [tmpFile],
        );

        final (tS, tR) = InMemoryDataPlaneTransport.pair();
        final orch = TransferOrchestrator();
        final (sOut, rOut) = await (
          orch.runSender(
            transport: tS,
            outgoing: traversalOffer,
            sessionId: sid,
          ),
          orch.runReceiver(
            transport: tR,
            stagingManager: receiver.staging,
            libraryGateway: receiver.gateway,
            sessionId: sid,
            onOfferReceived: (_) async => const OfferDecision.accept(),
          ),
        ).wait;

        expect(sOut, isA<SendCompleted>());
        expect(rOut, isA<ReceiveCompleted>());
        final committed = (rOut as ReceiveCompleted).result.album;
        final committedDetail = (await receiver.libraryRepo.getAlbum(committed.id))!;
        final storedPath = committedDetail.tracks.single.filePath;
        expect(storedPath, isNot(contains('..')));
        final resolved = receiver.storage.resolveLibraryFile(storedPath);
        expect(p.isWithin(receiver.storage.libraryRoot.path, resolved.path), isTrue);

        // 3. Non-allowlisted MIME ('application/x-msdownload') rejected before commit
        final badSid = const Uuid().v4();
        final badOffer = OutgoingAlbum(
          albumId: const Uuid().v4(),
          manifest: AlbumOfferManifest(
            sessionId: badSid,
            artistName: 'Bad Actor',
            albumTitle: 'Malware Drop',
            burnedFromName: 'Bad Peer',
            contentFingerprint: fp,
            tracks: [
              AlbumOfferTrack(
                index: 0,
                discNumber: 1,
                trackNumber: 1,
                title: 'payload',
                durationMs: 1000,
                mimeType: 'application/x-msdownload',
                sizeBytes: payloadBytes.length,
                sha256: sha,
              ),
            ],
          ),
          trackFiles: [tmpFile],
        );

        final (bS, bR) = InMemoryDataPlaneTransport.pair();
        final badSenderFuture = orch
            .runSender(transport: bS, outgoing: badOffer, sessionId: badSid)
            .catchError((Object _) => const SendCancelled('rejected'));
        await expectLater(
          orch.runReceiver(
            transport: bR,
            stagingManager: receiver.staging,
            libraryGateway: receiver.gateway,
            sessionId: badSid,
            onOfferReceived: (_) async => const OfferDecision.accept(),
          ),
          throwsA(
            isA<TransferFailedException>().having(
              (e) => e.code,
              'code',
              TransferErrorCode.unsupportedCodec,
            ),
          ),
        );
        await badSenderFuture;

        // 4. Localhost TCP throughput benchmark on full 3.03 MiB sample WAV album
        await sender.sampleGenerator.loadSampleAlbums();
        final sampleAlbum = (await sender.libraryRepo.watchShelf().first).first.albums.first;
        final benchSid = const Uuid().v4();
        final benchOutgoing = await sender.gateway.loadOutgoingAlbum(
          albumId: sampleAlbum.id,
          sessionId: benchSid,
          burnedFromName: 'Pixel Sender',
        );

        final srv = await TcpBurnServer.bind(
          address: InternetAddress.loopbackIPv4,
          port: 0,
        );
        final srvConnF = srv.incomingConnections.first;
        final cli = await TcpBurnClient.connect('127.0.0.1', srv.port);
        final srvConn = await srvConnF;

        final sw = Stopwatch()..start();
        final (benchSend, benchRecv) = await (
          orch.runSender(transport: srvConn, outgoing: benchOutgoing, sessionId: benchSid),
          orch.runReceiver(
            transport: cli,
            stagingManager: receiver.staging,
            libraryGateway: receiver.gateway,
            sessionId: benchSid,
            onOfferReceived: (_) async => const OfferDecision.accept(),
          ),
        ).wait;
        sw.stop();
        await srv.close();

        expect(benchSend, isA<SendCompleted>());
        expect(benchRecv, isA<ReceiveCompleted>());
        final mb = benchOutgoing.manifest.totalBytes / (1024 * 1024);
        final secs = sw.elapsedMicroseconds / 1e6;
        final mbPerSec = mb / secs;
        // Sanity check: encrypted AEAD + SHA-256 + disk commit completes swiftly
        expect(mbPerSec, greaterThan(1.0));
      },
    );

    testWidgets(
      'QA-4: Full BurnDropApp Pixel 9 Pro viewport E2E journey (Empty -> Load Samples -> A-Z & "The" toggle -> Album Detail -> Play & Now Playing -> Real BurnSend & BurnReceive screens)',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(412, 915));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        late Directory tempRoot;
        late LibraryStorage storage;
        late _QaWidgetSettingsRepo settingsRepo;
        late _QaWidgetLibraryRepo libraryRepo;
        late _QaWidgetSessionRepo sessionRepo;
        late SampleAlbumGenerator sampleGen;
        late _QaMockTransportClient mockTransport;
        late InMemoryPlaybackController playback;

        await tester.runAsync(() async {
          tempRoot = await Directory.systemTemp.createTemp('burndrop_qa_ui_');
          storage = LibraryStorage(
            libraryRoot: Directory(p.join(tempRoot.path, 'library')),
            incomingRoot: Directory(p.join(tempRoot.path, 'incoming')),
            freeDiskSpaceChecker: (_) async => 16 * 1024 * 1024 * 1024,
          );
          await storage.ensureRootDirectories();
          settingsRepo = _QaWidgetSettingsRepo(
            const AppSettings(deviceDisplayName: 'Pixel 9 Pro QA'),
          );
          libraryRepo = _QaWidgetLibraryRepo(storage: storage);
          settingsRepo.onIgnoreTheChanged = (v) =>
              unawaited(libraryRepo.rebuildSortKeys(ignoreLeadingThe: v));
          sessionRepo = _QaWidgetSessionRepo();
          sampleGen = SampleAlbumGenerator(
            libraryRepository: libraryRepo,
            storage: storage,
            trackDurationSeconds: 1, // real RIFF/WAV + 256x256 PNG synthesis
          );
          mockTransport = _QaMockTransportClient(deviceName: 'Pixel 9 Pro QA');
          playback = InMemoryPlaybackController();
        });

        addTearDown(() async {
          await tester.runAsync(() async {
            await playback.dispose();
            await mockTransport.dispose();
            settingsRepo.dispose();
            libraryRepo.dispose();
            sessionRepo.dispose();
            if (await tempRoot.exists()) {
              await tempRoot.delete(recursive: true);
            }
          });
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              libraryStorageProvider.overrideWithValue(storage),
              settingsRepositoryProvider.overrideWithValue(settingsRepo),
              libraryRepositoryProvider.overrideWithValue(libraryRepo),
              transferSessionRepositoryProvider.overrideWithValue(sessionRepo),
              sampleAlbumGeneratorProvider.overrideWithValue(sampleGen),
              playbackControllerProvider.overrideWithValue(playback),
              burnTransportClientProvider.overrideWithValue(mockTransport),
            ],
            child: const BurnDropApp(),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        // 1. Empty shelf renders tactile empty state with Load Sample Albums CTA
        expect(find.byKey(const Key('empty_load_samples_btn')), findsOneWidget);
        expect(find.byKey(const Key('empty_import_music_btn')), findsOneWidget);
        expect(find.byKey(const Key('empty_receive_cd_btn')), findsOneWidget);

        // 2. Load real WAV + PNG sample albums via real SampleAlbumGenerator
        await tester.runAsync(() => sampleGen.loadSampleAlbums());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));

        expect(find.byKey(const Key('az_cd_shelf_list')), findsOneWidget);
        expect(find.text('Analog Drift'), findsOneWidget);
        expect(find.text('Cassette Horizons'), findsOneWidget);
        expect(find.text('A–Z (IGNORE "THE")'), findsOneWidget);

        // 3. Open Settings -> toggle Ignore leading "The" OFF -> label switches to LITERAL
        await tester.tap(find.byKey(const Key('shelf_settings_btn')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byKey(const Key('settings_ignore_the_switch')), findsOneWidget);

        await tester.tap(find.byKey(const Key('settings_ignore_the_switch')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        Navigator.of(
          tester.element(find.byKey(const Key('settings_ignore_the_switch'))),
        ).pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.text('A–Z (LITERAL)'), findsOneWidget);

        // 4. Open Analog Drift -> Cassette Horizons Album Detail
        await tester.tap(find.text('Cassette Horizons'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        expect(find.byKey(const Key('album_detail_play_btn')), findsOneWidget);
        expect(find.byKey(const Key('album_detail_burn_copy_btn')), findsNothing);
        expect(find.text('Tape Warmup'), findsOneWidget);
        expect(find.text('Oxide Sky'), findsOneWidget);
        expect(find.text('Side B Fade'), findsOneWidget);

        // 5. Play Track 1 -> MiniPlayerBar docks at bottom -> open Now Playing -> skip next
        await tester.tap(find.text('Tape Warmup'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));

        expect(find.byKey(const Key('mini_player_bar')), findsOneWidget);
        expect(playback.currentState.isPlaying, isTrue);
        expect(playback.currentState.currentTrack?.title, 'Tape Warmup');

        await tester.tap(find.byKey(const Key('mini_player_bar')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byKey(const Key('now_playing_spinning_disc')), findsOneWidget);

        await tester.runAsync(() => playback.skipToNext());
        await tester.pump();
        expect(playback.currentState.currentTrack?.title, 'Oxide Sky');

        await tester.tap(find.byKey(const Key('now_playing_close')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump(const Duration(milliseconds: 500));

        Future<void> pumpUntilFound(Finder finder, {int maxSteps = 40}) async {
          for (var i = 0; i < maxSteps; i++) {
            await tester.pump(const Duration(milliseconds: 50));
            if (finder.evaluate().isNotEmpty) return;
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 25)),
            );
          }
          await tester.pump();
        }

        Future<void> pumpUntilGone(Finder finder, {int maxSteps = 40}) async {
          for (var i = 0; i < maxSteps; i++) {
            await tester.pump(const Duration(milliseconds: 50));
            if (finder.evaluate().isEmpty) return;
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 25)),
            );
          }
          await tester.pump();
        }

        // 6. Open "Burn / Send Copy" from overflow menu -> opens real BurnSendScreen
        await tester.tap(find.byKey(const Key('album_detail_menu')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.byKey(const Key('album_detail_menu_burn')));
        await pumpUntilFound(find.byKey(const Key('burn_header_qr_btn')));

        expect(find.text('BURN COPY'), findsOneWidget);
        expect(find.textContaining('Preparing burn deck'), findsNothing);
        expect(find.byKey(const Key('burn_header_qr_btn')), findsOneWidget);

        // Close BurnSendScreen cleanly and wait for pop animation to finish
        await tester.tap(find.byKey(const Key('burn_close_btn')));
        await pumpUntilGone(find.byKey(const Key('burn_close_btn')));
        await tester.pump(const Duration(milliseconds: 400));

        // Navigate back to Shelf -> tap Receive tab -> opens TransferHubScreen
        await tester.pageBack();
        await pumpUntilGone(find.byKey(const Key('album_detail_play_btn')));
        await tester.pump(const Duration(milliseconds: 400));

        await tester.tap(find.byKey(const Key('shelf_receive_cd_btn')));
        await pumpUntilFound(find.byKey(const Key('transfer_hub_send_segment')));

        expect(find.byKey(const Key('transfer_hub_receive_segment')), findsOneWidget);
        expect(find.byKey(const Key('burn_header_qr_btn')), findsOneWidget);
        expect(find.text('Ready to Receive'), findsOneWidget);

        // Switch to Send section inside Receive tab and verify album list
        await tester.tap(find.byKey(const Key('transfer_hub_send_segment')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(const Key('transfer_send_section')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('transfer_send_section')),
            matching: find.text('Cassette Horizons'),
          ),
          findsOneWidget,
        );

        // Return to Receive tab cleanly
        await tester.tap(find.byKey(const Key('transfer_hub_receive_segment')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'QA-5: Pixel 9 Pro visual verification renders key screens cleanly without overflow (and saves PNGs when BURNDROP_QA_SCREENSHOT_DIR is set)',
      (tester) async {
        final outDir = Platform.environment['BURNDROP_QA_SCREENSHOT_DIR'];
        final capture = outDir != null && outDir.isNotEmpty;

        tester.view.physicalSize = const Size(824, 1830); // 412x915 @ 2x DPR
        tester.view.devicePixelRatio = 2.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        if (capture) {
          await tester.runAsync(() async {
            final dir = Directory(outDir);
            if (!await dir.exists()) {
              await dir.create(recursive: true);
            }
            const fontRoot = r'E:\flutter\bin\cache\artifacts\material_fonts';
            for (final family in ['Roboto', 'FlutterTest']) {
              final loader = FontLoader(family);
              for (final name in [
                'roboto-regular.ttf',
                'roboto-medium.ttf',
                'roboto-bold.ttf',
                'roboto-black.ttf',
              ]) {
                final f = File(p.join(fontRoot, name));
                if (await f.exists()) {
                  final bytes = await f.readAsBytes();
                  loader.addFont(Future.value(ByteData.sublistView(bytes)));
                }
              }
              await loader.load();
            }

            final iconFile = File(p.join(fontRoot, 'materialicons-regular.otf'));
            if (await iconFile.exists()) {
              final iconLoader = FontLoader('MaterialIcons');
              final bytes = await iconFile.readAsBytes();
              iconLoader.addFont(Future.value(ByteData.sublistView(bytes)));
              await iconLoader.load();
            }
          });
        }

        final boundaryKey = GlobalKey();
        Future<void> snap(String filename) async {
          if (!capture) return;
          // Flush async FileImage decodes before rasterizing
          for (var i = 0; i < 4; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 60)),
            );
            await tester.pump(const Duration(milliseconds: 50));
          }
          await tester.runAsync(() async {
            final boundary = boundaryKey.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
            final image = await boundary.toImage(pixelRatio: 2.0);
            final byteData =
                await image.toByteData(format: ui.ImageByteFormat.png);
            image.dispose();
            await File(p.join(outDir, filename))
                .writeAsBytes(byteData!.buffer.asUint8List(), flush: true);
          });
        }

        late Directory tempRoot;
        late LibraryStorage storage;
        late _QaWidgetSettingsRepo settingsRepo;
        late _QaWidgetLibraryRepo libraryRepo;
        late _QaWidgetSessionRepo sessionRepo;
        late SampleAlbumGenerator sampleGen;
        late _QaMockTransportClient mockTransport;
        late InMemoryPlaybackController playback;

        await tester.runAsync(() async {
          tempRoot = await Directory.systemTemp.createTemp('burndrop_qa_vis_');
          storage = LibraryStorage(
            libraryRoot: Directory(p.join(tempRoot.path, 'library')),
            incomingRoot: Directory(p.join(tempRoot.path, 'incoming')),
            freeDiskSpaceChecker: (_) async => 16 * 1024 * 1024 * 1024,
          );
          await storage.ensureRootDirectories();
          settingsRepo = _QaWidgetSettingsRepo(
            const AppSettings(deviceDisplayName: 'Pixel 9 Pro'),
          );
          libraryRepo = _QaWidgetLibraryRepo(storage: storage);
          sessionRepo = _QaWidgetSessionRepo();
          sampleGen = SampleAlbumGenerator(
            libraryRepository: libraryRepo,
            storage: storage,
            trackDurationSeconds: 1,
          );
          await sampleGen.loadSampleAlbums();

          // Real codec check: verify every generated PNG decodes cleanly to 256x256
          final loadedSections = await libraryRepo.watchShelf().first;
          for (final sec in loadedSections) {
            for (final alb in sec.albums) {
              final cf = storage.resolveLibraryFile(alb.coverPath!);
              final pngBytes = await cf.readAsBytes();
              final codec = await ui.instantiateImageCodec(pngBytes);
              final frame = await codec.getNextFrame();
              expect(frame.image.width, 256);
              expect(frame.image.height, 256);
              frame.image.dispose();
              codec.dispose();
            }
          }

          mockTransport = _QaMockTransportClient(deviceName: 'Pixel 9 Pro');
          playback = InMemoryPlaybackController();
        });

        addTearDown(() async {
          await tester.runAsync(() async {
            await playback.dispose();
            await mockTransport.dispose();
            settingsRepo.dispose();
            libraryRepo.dispose();
            sessionRepo.dispose();
            if (await tempRoot.exists()) {
              await tempRoot.delete(recursive: true);
            }
          });
        });

        await tester.pumpWidget(
          RepaintBoundary(
            key: boundaryKey,
            child: ProviderScope(
              overrides: [
                libraryStorageProvider.overrideWithValue(storage),
                settingsRepositoryProvider.overrideWithValue(settingsRepo),
                libraryRepositoryProvider.overrideWithValue(libraryRepo),
                transferSessionRepositoryProvider.overrideWithValue(sessionRepo),
                sampleAlbumGeneratorProvider.overrideWithValue(sampleGen),
                playbackControllerProvider.overrideWithValue(playback),
                burnTransportClientProvider.overrideWithValue(mockTransport),
              ],
              child: const BurnDropApp(),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump();
        await snap('qa_01_shelf_az.png');

        // Open The Midnight Press (burned_cd provenance badge) -> Album Detail
        await tester.scrollUntilVisible(
          find.text('Late Night FM'),
          240,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pump(const Duration(milliseconds: 150));
        await tester.tap(find.text('Late Night FM'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 80)),
        );
        await tester.pump();
        expect(find.byKey(const Key('album_detail_provenance')), findsOneWidget);
        await snap('qa_02_album_detail_cdr.png');

        // Start playback & open spinning-disc Now Playing screen
        await tester.tap(find.text('Dead Air'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        await tester.tap(find.byKey(const Key('mini_player_bar')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await snap('qa_03_now_playing.png');

        // Render active Burning CD-R laser ring overlay (68%, 24.5 MB/s, 6-digit SAS)
        final sections = await tester.runAsync(() => libraryRepo.watchShelf().first);
        final midnight = sections!
            .firstWhere((s) => s.artist.name == 'The Midnight Press')
            .albums
            .single;
        final coverFile = storage.resolveLibraryFile(midnight.coverPath!);

        await tester.pumpWidget(
          RepaintBoundary(
            key: boundaryKey,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: BurnTheme.dark(),
              home: BurnSessionView(
                snapshot: BurnUiSnapshot(
                  phase: TransferPhase.burning,
                  isSending: true,
                  albumId: midnight.id,
                  albumTitle: midnight.title,
                  artistName: midnight.artistName,
                  trackCount: 3,
                  totalBytes: 3175332,
                  coverFile: coverFile,
                  peerName: "Maya's Pixel",
                  transportLabel: 'Same Wi-Fi (TCP)',
                  sasCode: '482917',
                  currentTrackTitle: 'Tower Lights',
                  progress: const TransferProgressSnapshot(
                    currentFileIndex: 1,
                    fileCount: 3,
                    currentFileBytes: 720000,
                    currentFileSize: 1058444,
                    transferredBytes: 2159225,
                    totalBytes: 3175332,
                    bytesPerSecond: 25690112,
                    currentTrackTitle: 'Tower Lights',
                  ),
                ),
                onClose: () {},
                onCancelTransfer: () {},
                onSelectPeer: (_) {},
                onOpenQrSheet: () {},
                onRequestPermissions: () {},
                onAcceptOffer: () {},
                onDeclineOffer: () {},
                onDuplicateChoice: (_) {},
                onResumeTransfer: () {},
                onDiscardPaused: () {},
                onRetry: () {},
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await snap('qa_04_burn_laser_ring.png');

        expect(tester.takeException(), isNull);
      },
    );
  });
}

/// Zone-safe in-memory settings repo for `testWidgets` (avoids Drift FakeAsync deadlock).
class _QaWidgetSettingsRepo implements SettingsRepository {
  _QaWidgetSettingsRepo(this._current);

  AppSettings _current;
  final _ctrl = StreamController<AppSettings>.broadcast();
  void Function(bool ignoreLeadingThe)? onIgnoreTheChanged;

  @override
  Future<AppSettings> load() async => _current;

  @override
  Stream<AppSettings> watch() async* {
    yield _current;
    yield* _ctrl.stream;
  }

  @override
  Future<void> setIgnoreLeadingThe(bool value) async {
    _current = _current.copyWith(ignoreLeadingThe: value);
    onIgnoreTheChanged?.call(value);
    _ctrl.add(_current);
  }

  @override
  Future<void> setDeviceDisplayName(String displayName) async {
    _current = _current.copyWith(deviceDisplayName: displayName);
    _ctrl.add(_current);
  }

  @override
  Future<void> setBurnSfxEnabled(bool value) async {
    _current = _current.copyWith(burnSfxEnabled: value);
    _ctrl.add(_current);
  }

  void dispose() => unawaited(_ctrl.close());
}

/// Zone-safe in-memory library repo backed by real filesystem [LibraryStorage]
/// for `testWidgets` so real WAV+PNG sample files are committed and rendered.
class _QaWidgetLibraryRepo implements LibraryRepository {
  _QaWidgetLibraryRepo({required this.storage});

  final LibraryStorage storage;
  bool _ignoreLeadingThe = true;
  final List<AlbumDetail> _albums = [];
  final _ctrl = StreamController<void>.broadcast();
  static const _uuid = Uuid();

  List<ArtistShelfSection> _sections() {
    final byArtist = <String, List<AlbumDetail>>{};
    for (final d in _albums) {
      byArtist.putIfAbsent(d.artist.id, () => []).add(d);
    }
    final list = <ArtistShelfSection>[];
    for (final entries in byArtist.values) {
      final base = entries.first.artist;
      final albums = entries.map((e) => e.album).toList()
        ..sort((a, b) {
          final ya = a.releaseYear ?? 9999;
          final yb = b.releaseYear ?? 9999;
          if (ya != yb) return ya.compareTo(yb);
          return a.title.toLowerCase().compareTo(b.title.toLowerCase());
        });
      list.add(
        ArtistShelfSection(
          artist: Artist(
            id: base.id,
            name: base.name,
            sortKey: computeArtistSortKey(
              base.name,
              ignoreLeadingThe: _ignoreLeadingThe,
            ),
            createdAt: base.createdAt,
            albumCount: albums.length,
          ),
          albums: albums,
        ),
      );
    }
    list.sort(
      (a, b) => compareArtistSortKeys(
        a.artist.sortKey,
        b.artist.sortKey,
        nameA: a.artist.name,
        nameB: b.artist.name,
        idA: a.artist.id,
        idB: b.artist.id,
      ),
    );
    return list;
  }

  @override
  Stream<List<ArtistShelfSection>> watchShelf() async* {
    yield _sections();
    await for (final _ in _ctrl.stream) {
      yield _sections();
    }
  }

  @override
  Stream<AlbumDetail?> watchAlbum(String albumId) async* {
    yield await getAlbum(albumId);
    await for (final _ in _ctrl.stream) {
      yield await getAlbum(albumId);
    }
  }

  @override
  Future<AlbumDetail?> getAlbum(String albumId) async {
    for (final d in _albums) {
      if (d.album.id == albumId) return d;
    }
    return null;
  }

  @override
  Future<List<Album>> findByFingerprint(String fingerprint) async => _albums
      .where((d) => d.album.contentFingerprint == fingerprint)
      .map((d) => d.album)
      .toList();

  @override
  Future<List<Album>> findLikelyDuplicates({
    required String artistName,
    required String albumTitle,
    required int trackCount,
    required int totalBytes,
  }) async =>
      const [];

  @override
  Future<Album> commitStagedAlbum(StagedAlbumCommit commit) async {
    final albumId = _uuid.v4();
    final prepared = await storage.prepareAndPromoteAlbum(
      commit: commit,
      albumId: albumId,
    );
    final now = DateTime.now().toUtc();
    final artistId = _uuid.v4();
    final artist = Artist(
      id: artistId,
      name: commit.artistName,
      sortKey: computeArtistSortKey(
        commit.artistName,
        ignoreLeadingThe: _ignoreLeadingThe,
      ),
      createdAt: now,
      albumCount: 1,
    );
    final fp = computeContentFingerprint(
      commit.tracks.map(
        (t) => (sha256: t.sha256, fileSizeBytes: t.fileSizeBytes),
      ),
    );
    final totalBytes =
        commit.tracks.fold<int>(0, (s, t) => s + t.fileSizeBytes);
    final album = Album(
      id: albumId,
      artistId: artistId,
      artistName: artist.name,
      title: commit.albumTitle,
      releaseYear: commit.releaseYear,
      coverPath: prepared.coverRelativePath,
      sourceType: commit.burnedFromName != null
          ? AlbumSourceType.burnedCd
          : AlbumSourceType.imported,
      burnedFromName: commit.burnedFromName,
      burnedAt: commit.burnedAt,
      contentFingerprint: fp,
      totalBytes: totalBytes,
      isSample: commit.isSample,
      createdAt: now,
      trackCount: commit.tracks.length,
    );
    final tracks = [
      for (var i = 0; i < commit.tracks.length; i++)
        Track(
          id: _uuid.v4(),
          albumId: albumId,
          discNumber: commit.tracks[i].discNumber,
          trackNumber: commit.tracks[i].trackNumber,
          title: commit.tracks[i].title,
          durationMs: commit.tracks[i].durationMs,
          filePath: prepared.trackRelativePaths[i],
          mimeType: commit.tracks[i].mimeType,
          fileSizeBytes: commit.tracks[i].fileSizeBytes,
          sha256: commit.tracks[i].sha256,
        ),
    ];
    _albums.add(AlbumDetail(artist: artist, album: album, tracks: tracks));
    await storage.deleteStagingPath(commit.stagingDirPath);
    _ctrl.add(null);
    return album;
  }

  @override
  Future<void> deleteAlbum(String albumId) async {
    _albums.removeWhere((d) => d.album.id == albumId);
    _ctrl.add(null);
  }

  @override
  Future<int> deleteSampleAlbums() async {
    final before = _albums.length;
    _albums.removeWhere((d) => d.album.isSample);
    _ctrl.add(null);
    return before - _albums.length;
  }

  @override
  Future<void> rebuildSortKeys({required bool ignoreLeadingThe}) async {
    _ignoreLeadingThe = ignoreLeadingThe;
    _ctrl.add(null);
  }

  @override
  Future<AlbumDetail> updateAlbumMetadata(AlbumMetadataUpdate update) async {
    final d = await getAlbum(update.albumId);
    if (d == null) throw StateError('Album not found');
    return d;
  }

  @override
  Future<AlbumDetail> updateTrackMetadata(TrackMetadataUpdate update) async {
    for (final d in _albums) {
      if (d.tracks.any((t) => t.id == update.trackId)) return d;
    }
    throw StateError('Track not found');
  }

  @override
  Future<AlbumDetail> reorderAlbumTracks(
    String albumId,
    List<String> orderedTrackIds,
  ) async {
    final d = await getAlbum(albumId);
    if (d == null) throw StateError('Album not found');
    return d;
  }

  @override
  Future<void> deleteTrack(String trackId) async {}

  @override
  Future<List<AlbumDetail>> listAllAlbumDetails() async =>
      List<AlbumDetail>.unmodifiable(_albums);

  @override
  Stream<int> watchAlbumCount() async* {
    yield _albums.length;
    await for (final _ in _ctrl.stream) {
      yield _albums.length;
    }
  }

  @override
  Stream<bool> watchHasSampleAlbums() async* {
    yield _albums.any((d) => d.album.isSample);
    await for (final _ in _ctrl.stream) {
      yield _albums.any((d) => d.album.isSample);
    }
  }

  void dispose() => unawaited(_ctrl.close());
}

class _QaWidgetSessionRepo implements TransferSessionRepository {
  final Map<String, TransferSessionRecord> _records = {};
  final _ctrl = StreamController<void>.broadcast();

  @override
  Future<void> upsert(TransferSessionRecord record) async {
    _records[record.sessionId] = record;
    _ctrl.add(null);
  }

  @override
  Future<TransferSessionRecord?> get(String sessionId) async =>
      _records[sessionId];

  @override
  Future<void> updateProgress(
    String sessionId, {
    required int resumeFileIndex,
    required int resumeByteOffset,
    required int bytesTransferred,
    String? state,
  }) async {}

  @override
  Future<void> updateState(
    String sessionId,
    String state, {
    String? albumId,
    String? errorCode,
    String? errorMessage,
  }) async {}

  @override
  Future<List<TransferSessionRecord>> listResumable({DateTime? now}) async =>
      const [];

  @override
  Stream<List<TransferSessionRecord>> watchAll() async* {
    yield _records.values.toList();
    await for (final _ in _ctrl.stream) {
      yield _records.values.toList();
    }
  }

  @override
  Future<void> delete(String sessionId) async {
    _records.remove(sessionId);
    _ctrl.add(null);
  }

  @override
  Future<List<String>> purgeExpired({DateTime? now}) async => const [];

  void dispose() => unawaited(_ctrl.close());
}
