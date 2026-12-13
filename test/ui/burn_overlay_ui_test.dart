import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:burn_transport/burn_transport.dart';
import 'package:burndrop/app/providers.dart';
import 'package:burndrop/app/router.dart';
import 'package:burndrop/core/models/models.dart';
import 'package:burndrop/core/storage/library_storage.dart';
import 'package:burndrop/core/theme/theme.dart';
import 'package:burndrop/features/burn/data/burn_data.dart';
import 'package:burndrop/features/burn/domain/burn_domain.dart';
import 'package:burndrop/features/burn/presentation/burn_screens.dart';
import 'package:burndrop/features/burn/presentation/burn_session_view.dart';
import 'package:burndrop/features/burn/presentation/widgets/duplicate_album_dialog.dart';
import 'package:burndrop/features/burn/presentation/widgets/qr_burn_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'ui_test_fakes.dart';

class _FakeBurnTransportClient implements BurnTransportClient {
  final _peerDiscovered = StreamController<DiscoveredPeer>.broadcast();
  final _peerLost = StreamController<String>.broadcast();
  final _proximityLockOn = StreamController<ProximityLockOnEvent>.broadcast();
  final _bleControl = StreamController<BleControlEvent>.broadcast();
  final _uwbConfig = StreamController<UwbConfigEvent>.broadcast();
  final _p2pOpened = StreamController<P2pChannelOpenedEvent>.broadcast();
  final _p2pData = StreamController<P2pChannelDataEvent>.broadcast();
  final _p2pClosed = StreamController<P2pChannelClosedEvent>.broadcast();
  final _linkState = StreamController<LinkStateEvent>.broadcast();
  final _nativeError = StreamController<NativeErrorEvent>.broadcast();
  final _sharedFiles = StreamController<List<String>>.broadcast();

  void emitPeer(DiscoveredPeer peer) => _peerDiscovered.add(peer);
  void emitLockOn(ProximityLockOnEvent event) => _proximityLockOn.add(event);

  @override
  Stream<DiscoveredPeer> get peerDiscovered => _peerDiscovered.stream;
  @override
  Stream<String> get peerLost => _peerLost.stream;
  @override
  Stream<ProximityLockOnEvent> get proximityLockOn => _proximityLockOn.stream;
  @override
  Stream<BleControlEvent> get bleControlMessages => _bleControl.stream;
  @override
  Stream<UwbConfigEvent> get uwbLocalConfigReady => _uwbConfig.stream;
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

  @override
  Future<NativeCapabilities> getCapabilities() async => NativeCapabilities(
        os: TransportOs.android,
        deviceName: 'Pixel Test',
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
        uwbGranted: true,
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
          String peerId, String channel, Uint8List payload) async {}
  @override
  Future<void> disconnectBlePeer(String peerId) async {}
  @override
  Future<void> startUwbRanging(
          String peerId, Uint8List peerConfigBytes) async {}
  @override
  Future<void> stopUwbRanging() async {}
  @override
  Future<HotspotCredentials> startLocalHotspot() async => HotspotCredentials(
        ssid: 'BurnDrop_Test_AP',
        passphrase: 'passphrase1234',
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
  Future<String> openP2pChannel(String peerId) async => 'ch-1';
  @override
  Future<void> writeP2pChannel(String channelId, Uint8List data) async {}
  @override
  Future<void> closeP2pChannel(String channelId) async {}
  @override
  Future<void> startForegroundTransferService(
          String title, String subtitle, int progress) async {}
  @override
  Future<void> updateForegroundTransferProgress(
          String subtitle, int progress) async {}
  @override
  Future<void> stopForegroundTransferService() async {}
  @override
  Future<String?> getLocalIpAddress() async => '127.0.0.1';
  @override
  Future<int> getAvailableStorageBytes(String path) async =>
      2 * 1024 * 1024 * 1024;
  @override
  Future<AudioAnalysisResult> analyzeAudioFile(
          String filePath, int bucketCount) async =>
      AudioAnalysisResult(
        durationMs: 12000,
        sampleRate: 44100,
        channels: 2,
        waveformPeaks: List<double>.filled(bucketCount, 0.5),
      );
  @override
  Future<AudioRenderResult> renderAudioSegment(
          AudioRenderSegmentRequest request) async =>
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
    unawaited(_peerDiscovered.close());
    unawaited(_peerLost.close());
    unawaited(_proximityLockOn.close());
    unawaited(_bleControl.close());
    unawaited(_uwbConfig.close());
    unawaited(_p2pOpened.close());
    unawaited(_p2pData.close());
    unawaited(_p2pClosed.close());
    unawaited(_linkState.close());
    unawaited(_nativeError.close());
    unawaited(_sharedFiles.close());
  }
}

AlbumOfferManifest _sampleManifest({bool withOgg = false}) {
  final tracks = [
    AlbumOfferTrack(
      index: 0,
      mimeType: withOgg ? 'audio/ogg' : 'audio/wav',
      sizeBytes: 1058444,
      sha256: 'a' * 64,
      title: 'Dead Air',
      discNumber: 1,
      trackNumber: 1,
      durationMs: 12000,
    ),
    AlbumOfferTrack(
      index: 1,
      mimeType: 'audio/wav',
      sizeBytes: 1058444,
      sha256: 'b' * 64,
      title: 'Tower Lights',
      discNumber: 1,
      trackNumber: 2,
      durationMs: 12000,
    ),
  ];
  return AlbumOfferManifest(
    sessionId: 'sess-1',
    artistName: 'The Midnight Press',
    albumTitle: 'Late Night FM',
    releaseYear: 2019,
    burnedFromName: "Maya's Pixel",
    contentFingerprint: computeContentFingerprint(
      tracks.map((t) => (sha256: t.sha256, fileSizeBytes: t.sizeBytes)),
    ),
    tracks: tracks,
  );
}

Widget _wrapBurnView(
  BurnUiSnapshot snapshot, {
  VoidCallback? onClose,
  VoidCallback? onCancelTransfer,
  ValueChanged<DiscoveredPeer>? onSelectPeer,
  VoidCallback? onOpenQrSheet,
  VoidCallback? onRequestPermissions,
  VoidCallback? onAcceptOffer,
  VoidCallback? onDeclineOffer,
  ValueChanged<DuplicateAlbumChoice>? onDuplicateChoice,
  VoidCallback? onResumeTransfer,
  VoidCallback? onDiscardPaused,
  VoidCallback? onRetry,
  ValueChanged<String>? onPlayCompletedAlbum,
}) {
  return MaterialApp(
    theme: BurnTheme.dark(),
    home: BurnSessionView(
      snapshot: snapshot,
      onClose: onClose ?? () {},
      onCancelTransfer: onCancelTransfer ?? () {},
      onSelectPeer: onSelectPeer ?? (_) {},
      onOpenQrSheet: onOpenQrSheet ?? () {},
      onRequestPermissions: onRequestPermissions ?? () {},
      onAcceptOffer: onAcceptOffer ?? () {},
      onDeclineOffer: onDeclineOffer ?? () {},
      onDuplicateChoice: onDuplicateChoice ?? (_) {},
      onResumeTransfer: onResumeTransfer ?? () {},
      onDiscardPaused: onDiscardPaused ?? () {},
      onRetry: onRetry ?? () {},
      onPlayCompletedAlbum: onPlayCompletedAlbum,
    ),
  );
}

void main() {
  group('BurnSessionView state machine UI', () {
    testWidgets('ReadyToBurn displays album preview, QR CTA, and Nearby Radar peers',
        (tester) async {
      DiscoveredPeer? tappedPeer;
      var qrOpened = false;
      final peer = DiscoveredPeer(
        peerId: 'peer-1',
        displayName: "Maya's Pixel 9 Pro",
        os: TransportOs.android,
        role: TransportRole.receive,
        capabilitiesMask: 0x0D,
        sessionNonceHex: 'a1b2c3d4',
        transportHint: TransportHint.mdns,
        lanHost: '192.168.1.42',
        lanPort: 41234,
      );

      await tester.pumpWidget(
        _wrapBurnView(
          BurnUiSnapshot(
            phase: TransferPhase.readyToBurn,
            isSending: true,
            albumTitle: 'Cassette Horizons',
            artistName: 'Analog Drift',
            trackCount: 3,
            totalBytes: 3 * 1058444,
            peers: [peer],
            needsPermissions: true,
          ),
          onSelectPeer: (p) => tappedPeer = p,
          onOpenQrSheet: () => qrOpened = true,
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('burn_ready_send_stage')), findsOneWidget);
      expect(find.text('Cassette Horizons'), findsOneWidget);
      expect(find.byKey(const Key('permission_rationale_card')), findsOneWidget);
      expect(find.byKey(const Key('nearby_radar_panel')), findsOneWidget);
      expect(find.text("Maya's Pixel 9 Pro"), findsOneWidget);
      expect(find.textContaining('Same Wi-Fi'), findsOneWidget);

      await tester.tap(find.byKey(const Key('burn_show_qr_cta')));
      expect(qrOpened, isTrue);

      await tester.ensureVisible(find.byKey(const Key('radar_peer_peer-1')));
      await tester.tap(find.byKey(const Key('radar_peer_peer-1')));
      expect(tappedPeer?.peerId, 'peer-1');
    });

    testWidgets('ReadyToReceive displays Blank CD disc and Scan QR CTA',
        (tester) async {
      await tester.pumpWidget(
        _wrapBurnView(
          const BurnUiSnapshot(
            phase: TransferPhase.readyToReceive,
            isSending: false,
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('burn_ready_receive_stage')), findsOneWidget);
      expect(find.byKey(const Key('blank_cd_disc')), findsOneWidget);
      expect(find.text('Ready to Receive'), findsOneWidget);
      expect(find.byKey(const Key('receive_scan_qr_cta')), findsOneWidget);
    });

    testWidgets('ProximityLockOn renders NameDrop-style magnetic ripple overlay',
        (tester) async {
      await tester.pumpWidget(
        _wrapBurnView(
          const BurnUiSnapshot(
            phase: TransferPhase.proximityLockOn,
            isSending: true,
            peerName: "Sam's iPhone",
            triggerTier: 'uwb',
            distanceMeters: 0.11,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byKey(const Key('proximity_lock_on_overlay')), findsOneWidget);
      expect(find.text("Locked onto Sam's iPhone"), findsOneWidget);
      expect(find.text('UWB LOCK-ON • 11 CM'), findsOneWidget);
    });

    testWidgets('Incoming offer card warns on OGG/Opus codec and handles Accept/Decline',
        (tester) async {
      var accepted = false;
      var declined = false;
      final manifest = _sampleManifest(withOgg: true);

      await tester.pumpWidget(
        _wrapBurnView(
          BurnUiSnapshot(
            phase: TransferPhase.transportNegotiation,
            isSending: false,
            peerName: "Maya's Pixel",
            pendingOffer: manifest,
            sasCode: '482917',
          ),
          onAcceptOffer: () => accepted = true,
          onDeclineOffer: () => declined = true,
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('incoming_offer_card')), findsOneWidget);
      expect(find.text('Late Night FM'), findsOneWidget);
      expect(find.byKey(const Key('ios_codec_warning_banner')), findsOneWidget);
      expect(find.textContaining('482 917'), findsOneWidget);

      await tester.tap(find.byKey(const Key('incoming_offer_accept_btn')));
      expect(accepted, isTrue);

      await tester.tap(find.byKey(const Key('incoming_offer_decline_btn')));
      expect(declined, isTrue);
    });

    testWidgets('Duplicate album dialog exposes Keep Both, Replace Existing, and Cancel',
        (tester) async {
      DuplicateAlbumChoice? picked;
      final manifest = _sampleManifest();

      await tester.pumpWidget(
        _wrapBurnView(
          BurnUiSnapshot(
            phase: TransferPhase.transportNegotiation,
            isSending: false,
            peerName: "Maya's Pixel",
            pendingOffer: manifest,
            isDuplicateOffer: true,
          ),
          onDuplicateChoice: (c) => picked = c,
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('duplicate_album_dialog')), findsOneWidget);
      expect(find.text('Keep Both'), findsOneWidget);
      expect(find.text('Replace Existing'), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);

      await tester.tap(find.byKey(const Key('duplicate_replace_btn')));
      expect(picked, DuplicateAlbumChoice.replace);

      await tester.tap(find.byKey(const Key('duplicate_keep_both_btn')));
      expect(picked, DuplicateAlbumChoice.keepBoth);

      await tester.tap(find.byKey(const Key('duplicate_cancel_btn')));
      expect(picked, DuplicateAlbumChoice.cancel);
    });

    testWidgets('Burning phase renders radial laser progress ring, track label, MB/s, ETA & SAS',
        (tester) async {
      await tester.pumpWidget(
        _wrapBurnView(
          const BurnUiSnapshot(
            phase: TransferPhase.burning,
            isSending: true,
            albumTitle: 'Late Night FM',
            artistName: 'The Midnight Press',
            peerName: "Alex's Pixel",
            currentTrackTitle: 'Tower Lights',
            transportLabel: 'SAME WI-FI',
            sasCode: '123456',
            progress: TransferProgressSnapshot(
              totalBytes: 3175332,
              transferredBytes: 1587666,
              currentFileIndex: 1,
              fileCount: 3,
              bytesPerSecond: 14.5 * 1024 * 1024,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byKey(const Key('burn_laser_progress_stage')), findsOneWidget);
      expect(find.byKey(const Key('burn_progress_cd_disc')), findsOneWidget);
      expect(find.text('50%'), findsOneWidget);
      expect(find.text('Track 2 of 3 • Tower Lights'), findsOneWidget);
      expect(find.text('14.5 MB/s'), findsOneWidget);
      expect(find.byKey(const Key('burn_sas_badge')), findsOneWidget);
      expect(find.text('123 456'), findsOneWidget);
    });

    testWidgets(
        'Burning phase renders without RenderFlex overflow on Pixel 412x915 and compact 360x780 viewports',
        (tester) async {
      for (final size in const [Size(412, 915), Size(360, 780)]) {
        await tester.binding.setSurfaceSize(size);
        await tester.pumpWidget(
          _wrapBurnView(
            const BurnUiSnapshot(
              phase: TransferPhase.burning,
              isSending: true,
              albumTitle: 'Late Night FM (Extended Deluxe Edition)',
              artistName: 'The Midnight Press',
              peerName: "Maya's Pixel 9 Pro",
              currentTrackTitle: 'Tower Lights (Live Studio Mix)',
              transportLabel: 'Same Wi-Fi (TCP)',
              sasCode: '482917',
              progress: TransferProgressSnapshot(
                totalBytes: 3175332,
                transferredBytes: 1587666,
                currentFileIndex: 1,
                fileCount: 3,
                bytesPerSecond: 14.5 * 1024 * 1024,
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));

        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('burn_laser_progress_stage')), findsOneWidget);
        expect(find.byKey(const Key('burn_sas_badge')), findsOneWidget);
      }
      await tester.binding.setSurfaceSize(null);
    });

    testWidgets('PausedResumable displays checkpoint banner and Resume/Discard actions',
        (tester) async {
      var resumed = false;
      var discarded = false;

      await tester.pumpWidget(
        _wrapBurnView(
          const BurnUiSnapshot(
            phase: TransferPhase.pausedResumable,
            isSending: false,
            albumTitle: 'Nordic Static',
            artistName: 'Björkholm Trio',
            peerName: "Maya's Pixel",
            resumeFileIndex: 1,
            trackCount: 3,
            progress: TransferProgressSnapshot(
              totalBytes: 3000000,
              transferredBytes: 1440000,
              currentFileIndex: 1,
              fileCount: 3,
            ),
          ),
          onResumeTransfer: () => resumed = true,
          onDiscardPaused: () => discarded = true,
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('burn_paused_stage')), findsOneWidget);
      expect(find.byKey(const Key('paused_resume_banner')), findsOneWidget);
      expect(find.textContaining('48%'), findsWidgets);

      await tester.tap(find.byKey(const Key('paused_resume_btn')));
      expect(resumed, isTrue);

      await tester.tap(find.byKey(const Key('paused_discard_btn')));
      expect(discarded, isTrue);
    });

    testWidgets('Completed phase shows SHA-256 verified badge and Play Album CTA',
        (tester) async {
      String? playedAlbumId;

      await tester.pumpWidget(
        _wrapBurnView(
          const BurnUiSnapshot(
            phase: TransferPhase.completed,
            isSending: false,
            completedAlbumId: 'alb-99',
            albumTitle: 'Late Night FM',
            artistName: 'The Midnight Press',
            peerName: "Maya's Pixel",
          ),
          onPlayCompletedAlbum: (id) => playedAlbumId = id,
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('burn_completed_stage')), findsOneWidget);
      expect(find.text('100% SHA-256 VERIFIED'), findsOneWidget);
      expect(find.text('Burn Complete!'), findsOneWidget);
      expect(find.textContaining("Burned from Maya's Pixel"), findsOneWidget);

      await tester.tap(find.byKey(const Key('burn_complete_play_btn')));
      expect(playedAlbumId, 'alb-99');
    });

    testWidgets('Failed phase surfaces error code and Retry/QR recovery buttons',
        (tester) async {
      var retried = false;

      await tester.pumpWidget(
        _wrapBurnView(
          const BurnUiSnapshot(
            phase: TransferPhase.failed,
            isSending: false,
            failure: TransferFailure(
              BurnErrorCode.hashMismatch,
              'Track 2 failed SHA-256 integrity check.',
            ),
          ),
          onRetry: () => retried = true,
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('burn_failed_stage')), findsOneWidget);
      expect(find.text('HASH MISMATCH'), findsOneWidget);
      expect(find.textContaining('SHA-256 integrity check'), findsOneWidget);

      await tester.tap(find.byKey(const Key('burn_retry_btn')));
      expect(retried, isTrue);
    });

    testWidgets('QR display and manual QR scanner fallback sheets work cleanly',
        (tester) async {
      String? scanned;

      await tester.pumpWidget(
        MaterialApp(
          theme: BurnTheme.dark(),
          home: const Scaffold(
            body: QrBurnDisplaySheet(
              qrPayload: 'BURN1:TESTPAYLOAD12345',
              albumTitle: 'Cassette Horizons',
              endpointHint: '192.168.1.10:42000',
            ),
          ),
        ),
      );
      expect(find.byKey(const Key('qr_burn_code_card')), findsOneWidget);
      expect(find.text('Endpoint: 192.168.1.10:42000'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          theme: BurnTheme.dark(),
          home: Scaffold(
            body: QrBurnScannerSheet(
              enableCamera: false,
              onCodeScanned: (code) => scanned = code,
            ),
          ),
        ),
      );

      await tester.enterText(
        find.byKey(const Key('qr_manual_input_field')),
        'INVALID',
      );
      await tester.tap(find.byKey(const Key('qr_manual_connect_btn')));
      await tester.pump();
      expect(find.textContaining('BURN1:'), findsWidgets);
      expect(scanned, isNull);

      await tester.enterText(
        find.byKey(const Key('qr_manual_input_field')),
        'BURN1:VALIDCODE',
      );
      await tester.tap(find.byKey(const Key('qr_manual_connect_btn')));
      await tester.pump();
      expect(scanned, 'BURN1:VALIDCODE');
    });

    testWidgets('Riverpod BurnSendScreen arms real sample album and opens BURN1 QR sheet',
        (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('burndrop_send_ui_');
      final storage = LibraryStorage(
        libraryRoot: Directory('${tempDir.path}/library')..createSync(recursive: true),
        incomingRoot: Directory('${tempDir.path}/incoming')..createSync(recursive: true),
      );
      final libraryRepo = InMemoryLibraryRepository();
      final samples = buildInMemorySampleAlbums(libraryRoot: storage.libraryRoot);
      libraryRepo.seedAlbums(samples);
      final sampleAlbum = samples.first.album;

      final settingsRepo = InMemorySettingsRepository();
      final sessionRepo = InMemoryTransferSessionRepository();
      final fakeTransport = _FakeBurnTransportClient();

      final container = ProviderContainer(
        overrides: [
          libraryStorageProvider.overrideWithValue(storage),
          libraryRepositoryProvider.overrideWithValue(libraryRepo),
          settingsRepositoryProvider.overrideWithValue(settingsRepo),
          transferSessionRepositoryProvider.overrideWithValue(sessionRepo),
          burnTransportClientProvider.overrideWithValue(fakeTransport),
        ],
      );

      await tester.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: BurnTheme.dark(),
            home: BurnSendScreen(albumId: sampleAlbum.id),
          ),
        ),
      );
      await tester.pump();
      for (var i = 0; i < 40; i++) {
        if (container.read(burnControllerProvider).state ==
            TransferState.readyToBurn) {
          break;
        }
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }

      expect(find.byKey(const Key('burn_ready_send_stage')), findsOneWidget);
      expect(find.text(sampleAlbum.title), findsOneWidget);
      expect(
        container.read(burnControllerProvider).qrPayload,
        startsWith('BURN1:'),
      );

      // Tap Show Burn Code (QR) and verify real QR sheet appears
      await tester.ensureVisible(find.byKey(const Key('burn_show_qr_cta')));
      await tester.tap(find.byKey(const Key('burn_show_qr_cta')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('qr_burn_code_card')), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      container.dispose();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      unawaited(fakeTransport.dispose());
      libraryRepo.dispose();
      settingsRepo.dispose();
      sessionRepo.dispose();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    testWidgets('Riverpod BurnReceiveScreen shows Blank CD, Nearby Radar peer, and Lock-On ripple',
        (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('burndrop_recv_ui_');
      final storage = LibraryStorage(
        libraryRoot: Directory('${tempDir.path}/library')..createSync(recursive: true),
        incomingRoot: Directory('${tempDir.path}/incoming')..createSync(recursive: true),
      );
      final libraryRepo = InMemoryLibraryRepository();
      final settingsRepo = InMemorySettingsRepository();
      final sessionRepo = InMemoryTransferSessionRepository();
      final fakeTransport = _FakeBurnTransportClient();

      final container = ProviderContainer(
        overrides: [
          libraryStorageProvider.overrideWithValue(storage),
          libraryRepositoryProvider.overrideWithValue(libraryRepo),
          settingsRepositoryProvider.overrideWithValue(settingsRepo),
          transferSessionRepositoryProvider.overrideWithValue(sessionRepo),
          burnTransportClientProvider.overrideWithValue(fakeTransport),
        ],
      );

      await tester.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: BurnTheme.dark(),
            home: const BurnReceiveScreen(),
          ),
        ),
      );
      await tester.pump();
      for (var i = 0; i < 40; i++) {
        if (container.read(burnControllerProvider).state ==
            TransferState.readyToReceive) {
          break;
        }
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }

      expect(find.byKey(const Key('burn_ready_receive_stage')), findsOneWidget);
      expect(find.byKey(const Key('blank_cd_disc')), findsOneWidget);

      // Emit a Nearby Radar sender peer through native transport stream
      fakeTransport.emitPeer(
        DiscoveredPeer(
          peerId: 'sender-pixel',
          displayName: "Maya's Pixel 9",
          os: TransportOs.android,
          role: TransportRole.send,
          capabilitiesMask: 0x0D,
          sessionNonceHex: 'deadbeef',
          transportHint: TransportHint.ble,
          rssi: -44,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text("Maya's Pixel 9"), findsOneWidget);

      // Emit UWB proximity lock-on event -> verify NameDrop-style ripple overlay appears
      fakeTransport.emitLockOn(
        const ProximityLockOnEvent(
          peerId: 'sender-pixel',
          triggerTier: 'uwb',
          distanceMeters: 0.12,
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));

      expect(find.byKey(const Key('proximity_lock_on_overlay')), findsOneWidget);
      expect(find.text("Locked onto Maya's Pixel 9"), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      container.dispose();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pump(const Duration(milliseconds: 150));
      unawaited(fakeTransport.dispose());
      libraryRepo.dispose();
      settingsRepo.dispose();
      sessionRepo.dispose();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    testWidgets('ShelfResumableBurnBanner displays persisted paused session and discards cleanly',
        (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('burndrop_banner_ui_');
      final storage = LibraryStorage(
        libraryRoot: Directory('${tempDir.path}/library')..createSync(recursive: true),
        incomingRoot: Directory('${tempDir.path}/incoming')..createSync(recursive: true),
      );
      final libraryRepo = InMemoryLibraryRepository();
      final settingsRepo = InMemorySettingsRepository();
      final sessionRepo = InMemoryTransferSessionRepository();
      final fakeTransport = _FakeBurnTransportClient();
      final now = DateTime.now().toUtc();
      await sessionRepo.upsert(
        TransferSessionRecord(
          sessionId: 'paused-sess-1',
          direction: TransferDirection.receive,
          peerName: "Maya's Pixel",
          albumTitle: 'Nordic Static',
          state: TransferSessionStates.pausedResumable,
          resumeFileIndex: 1,
          resumeByteOffset: 512000,
          totalBytes: 2000000,
          bytesTransferred: 1000000,
          createdAt: now,
          updatedAt: now,
          expiresAt: now.add(const Duration(hours: 24)),
        ),
      );

      addTearDown(() async {
        await fakeTransport.dispose();
        libraryRepo.dispose();
        settingsRepo.dispose();
        sessionRepo.dispose();
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            libraryStorageProvider.overrideWithValue(storage),
            libraryRepositoryProvider.overrideWithValue(libraryRepo),
            settingsRepositoryProvider.overrideWithValue(settingsRepo),
            transferSessionRepositoryProvider.overrideWithValue(sessionRepo),
            burnTransportClientProvider.overrideWithValue(fakeTransport),
          ],
          child: MaterialApp(
            theme: BurnTheme.dark(),
            home: const Scaffold(body: ShelfResumableBurnBanner()),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.byKey(const Key('paused_resume_banner')), findsOneWidget);
      expect(find.text('Nordic Static'), findsOneWidget);
      expect(find.text('50%'), findsOneWidget);

      await tester.tap(find.byKey(const Key('paused_discard_btn')));
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump();
        if (find.byKey(const Key('paused_resume_banner')).evaluate().isEmpty) {
          break;
        }
      }
      expect(find.byKey(const Key('paused_resume_banner')), findsNothing);
    });

    testWidgets(
        'ShelfResumableBurnBanner routes Resume CTA with ?resume= query param for send and receive',
        (tester) async {
      final sessionRepo = InMemoryTransferSessionRepository();
      final now = DateTime.now().toUtc();

      String? capturedBurnAlbumId;
      String? capturedBurnResumeId;
      String? capturedReceiveResumeId;

      final router = GoRouter(
        initialLocation: BurnRoutes.shelf,
        routes: [
          GoRoute(
            path: BurnRoutes.shelf,
            builder: (_, _) => const Scaffold(body: ShelfResumableBurnBanner()),
          ),
          GoRoute(
            path: BurnRoutes.burnPattern,
            builder: (_, state) {
              capturedBurnAlbumId = state.pathParameters['albumId'];
              capturedBurnResumeId = state.uri.queryParameters['resume'];
              return const Scaffold(body: Text('Burn Route'));
            },
          ),
          GoRoute(
            path: BurnRoutes.receive,
            builder: (_, state) {
              capturedReceiveResumeId = state.uri.queryParameters['resume'];
              return const Scaffold(body: Text('Receive Route'));
            },
          ),
        ],
      );

      addTearDown(() {
        router.dispose();
        sessionRepo.dispose();
      });

      // 1. Persisted paused SEND session routes to /burn/:albumId?resume=<sessionId>
      await sessionRepo.upsert(
        TransferSessionRecord(
          sessionId: 'paused-send-42',
          direction: TransferDirection.send,
          albumId: 'alb-send-1',
          peerName: "Sam's iPhone",
          albumTitle: 'Cassette Horizons',
          state: TransferSessionStates.pausedResumable,
          resumeFileIndex: 1,
          resumeByteOffset: 256000,
          totalBytes: 2000000,
          bytesTransferred: 750000,
          createdAt: now,
          updatedAt: now,
          expiresAt: now.add(const Duration(hours: 24)),
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            transferSessionRepositoryProvider.overrideWithValue(sessionRepo),
          ],
          child: MaterialApp.router(
            theme: BurnTheme.dark(),
            routerConfig: router,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.byKey(const Key('paused_resume_banner')), findsOneWidget);
      await tester.tap(find.byKey(const Key('paused_resume_btn')));
      await tester.pumpAndSettle();

      expect(find.text('Burn Route'), findsOneWidget);
      expect(capturedBurnAlbumId, 'alb-send-1');
      expect(capturedBurnResumeId, 'paused-send-42');

      // 2. Return to shelf and test persisted paused RECEIVE session -> /receive?resume=<sessionId>
      router.pop();
      await tester.pumpAndSettle();
      await sessionRepo.updateState('paused-send-42', TransferSessionStates.cancelled);
      await sessionRepo.upsert(
        TransferSessionRecord(
          sessionId: 'paused-recv-99',
          direction: TransferDirection.receive,
          peerName: "Maya's Pixel",
          albumTitle: 'Nordic Static',
          state: TransferSessionStates.pausedResumable,
          resumeFileIndex: 2,
          resumeByteOffset: 512000,
          totalBytes: 2000000,
          bytesTransferred: 1200000,
          createdAt: now,
          updatedAt: now.add(const Duration(seconds: 1)),
          expiresAt: now.add(const Duration(hours: 24)),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Nordic Static'), findsOneWidget);
      await tester.tap(find.byKey(const Key('paused_resume_btn')));
      await tester.pumpAndSettle();

      expect(find.text('Receive Route'), findsOneWidget);
      expect(capturedReceiveResumeId, 'paused-recv-99');
    });
  });
}
