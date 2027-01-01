import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:burn_transport/burn_transport.dart';
import 'package:burndrop/app/floating_bottom_dock.dart';
import 'package:burndrop/app/providers.dart';
import 'package:burndrop/core/models/models.dart';
import 'package:burndrop/core/storage/library_storage.dart';
import 'package:burndrop/core/theme/theme.dart';
import 'package:burndrop/features/burn/domain/burn_domain.dart';
import 'package:burndrop/features/burn/presentation/burn_session_view.dart';
import 'package:burndrop/features/burn/presentation/transfer_hub_screen.dart';
import 'package:burndrop/features/burn/presentation/widgets/duplicate_album_dialog.dart';
import 'package:burndrop/features/library/album_detail_view.dart';
import 'package:burndrop/features/library/cd_shelf_view.dart';
import 'package:burndrop/features/library/widgets/library_sheets.dart';
import 'package:burndrop/features/lyrics/domain/lyrics_models.dart';
import 'package:burndrop/features/lyrics/presentation/lyrics_editor_sheet.dart';
import 'package:burndrop/features/player/data/burn_audio_handler.dart';
import 'package:burndrop/features/player/domain/playback_state.dart';
import 'package:burndrop/features/player/presentation/now_playing_screen.dart';
import 'package:burndrop/features/playlists/presentation/playlist_detail_view.dart';
import 'package:burndrop/features/playlists/presentation/playlist_track_picker_sheet.dart';
import 'package:burndrop/features/playlists/presentation/playlists_view.dart';
import 'package:burndrop/features/studio/data/audio_studio_service.dart';
import 'package:burndrop/features/studio/presentation/album_editor_sheet.dart';
import 'package:burndrop/features/studio/presentation/audio_splicer_screen.dart';
import 'package:burndrop/features/studio/presentation/custom_album_creator_screen.dart';
import 'package:burndrop/features/studio/presentation/track_editor_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'ui_test_fakes.dart';

const String _galleryOutputDir =
    r'C:\Users\LJ\.gemini\antigravity\brain\87db913b-afb6-4e38-b113-62c4dda20011\ui_gallery';

const bool _captureEnabled =
    bool.fromEnvironment('CAPTURE_UI_GALLERY') || false;

bool get _shouldRunGallery =>
    _captureEnabled || Platform.environment['CAPTURE_UI_GALLERY'] == '1';

Future<void> _loadGalleryFonts() async {
  final fontDirs = [
    r'E:\flutter\bin\cache\artifacts\material_fonts',
    if (Platform.environment['FLUTTER_ROOT'] != null)
      p.join(Platform.environment['FLUTTER_ROOT']!, 'bin', 'cache', 'artifacts',
          'material_fonts'),
  ];

  String? materialFontsDir;
  for (final dir in fontDirs) {
    if (Directory(dir).existsSync()) {
      materialFontsDir = dir;
      break;
    }
  }
  if (materialFontsDir == null) return;

  final robotoLoader = FontLoader('Roboto');
  const robotoFiles = [
    'roboto-regular.ttf',
    'roboto-medium.ttf',
    'roboto-bold.ttf',
    'roboto-black.ttf',
    'roboto-light.ttf',
    'roboto-italic.ttf',
    'roboto-mediumitalic.ttf',
    'roboto-bolditalic.ttf',
  ];
  for (final f in robotoFiles) {
    final file = File(p.join(materialFontsDir, f));
    if (file.existsSync()) {
      final bytes = file.readAsBytesSync();
      robotoLoader.addFont(Future.value(ByteData.sublistView(bytes)));
    }
  }
  await robotoLoader.load();

  final iconsFile = File(p.join(materialFontsDir, 'materialicons-regular.otf'));
  if (iconsFile.existsSync()) {
    final iconsLoader = FontLoader('MaterialIcons');
    final bytes = iconsFile.readAsBytesSync();
    iconsLoader.addFont(Future.value(ByteData.sublistView(bytes)));
    await iconsLoader.load();
  }
}

ThemeData _galleryTheme() {
  final base = BurnTheme.dark();
  const roboto = TextStyle(fontFamily: 'Roboto');
  return base.copyWith(
    platform: TargetPlatform.android,
    textTheme: base.textTheme.apply(fontFamily: 'Roboto'),
    primaryTextTheme: base.primaryTextTheme.apply(fontFamily: 'Roboto'),
    appBarTheme: base.appBarTheme.copyWith(
      titleTextStyle: base.appBarTheme.titleTextStyle?.merge(roboto),
      toolbarTextStyle: const TextStyle(
        fontFamily: 'Roboto',
        color: BurnColors.textPrimary,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(BurnTouch.minTarget, BurnTouch.minTarget),
        textStyle: const TextStyle(
          fontFamily: 'Roboto',
          fontWeight: FontWeight.w700,
          fontSize: 14,
          letterSpacing: 0.1,
        ),
        padding: const EdgeInsets.symmetric(
          horizontal: BurnSpace.s250,
          vertical: BurnSpace.s150,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(BurnRadius.sm),
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(BurnTouch.minTarget, BurnTouch.minTarget),
        foregroundColor: BurnColors.textPrimary,
        backgroundColor: BurnColors.cabinetElevated.withValues(alpha: 0.5),
        side: const BorderSide(color: BurnColors.cabinetBorder),
        textStyle: const TextStyle(
          fontFamily: 'Roboto',
          fontWeight: FontWeight.w600,
          fontSize: 14,
        ),
        padding: const EdgeInsets.symmetric(
          horizontal: BurnSpace.s200,
          vertical: BurnSpace.s150,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(BurnRadius.sm),
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(BurnTouch.minTarget, BurnTouch.minTarget),
        foregroundColor: BurnColors.laserCyan,
        textStyle: const TextStyle(
          fontFamily: 'Roboto',
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
    snackBarTheme: base.snackBarTheme.copyWith(
      contentTextStyle: base.snackBarTheme.contentTextStyle?.merge(roboto),
    ),
  );
}

void main() {
  final skipGallery = !_shouldRunGallery;

  late List<ArtistShelfSection> sections;
  late List<AlbumDetail> allDetails;
  late AlbumDetail sampleDetail;
  late AlbumDetail burnedDetail;
  late AlbumDetail customDetail;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    if (!skipGallery) {
      Directory(_galleryOutputDir).createSync(recursive: true);
      await _loadGalleryFonts();
    }

    final now = DateTime.utc(2026, 12, 1);

    final aArtist = Artist(
      id: 'art-a',
      name: 'Analog Drift',
      sortKey: 'analog drift',
      createdAt: now,
      albumCount: 1,
    );
    final aAlbum = Album(
      id: 'alb-a',
      artistId: 'art-a',
      artistName: 'Analog Drift',
      title: 'Cassette Horizons',
      releaseYear: 1998,
      sourceType: AlbumSourceType.imported,
      contentFingerprint: 'fp-a',
      totalBytes: 42 * 1024 * 1024,
      createdAt: now,
      trackCount: 6,
    );
    sampleDetail = AlbumDetail(
      artist: aArtist,
      album: aAlbum,
      tracks: const [
        Track(
          id: 'tr-1',
          albumId: 'alb-a',
          trackNumber: 1,
          title: 'Warmup Static',
          filePath: 'alb-a/tracks/01_warmup_static.flac',
          mimeType: 'audio/flac',
          fileSizeBytes: 6800000,
          sha256: 'a1',
          durationMs: 184000,
        ),
        Track(
          id: 'tr-2',
          albumId: 'alb-a',
          trackNumber: 2,
          title: 'Chromed Overpass',
          filePath: 'alb-a/tracks/02_chromed_overpass.flac',
          mimeType: 'audio/flac',
          fileSizeBytes: 7400000,
          sha256: 'a2',
          durationMs: 258000,
        ),
        Track(
          id: 'tr-3',
          albumId: 'alb-a',
          trackNumber: 3,
          title: 'Neon Overpass',
          filePath: 'alb-a/tracks/03_neon_overpass.flac',
          mimeType: 'audio/flac',
          fileSizeBytes: 8100000,
          sha256: 'a3',
          durationMs: 242000,
        ),
        Track(
          id: 'tr-4',
          albumId: 'alb-a',
          trackNumber: 4,
          title: 'Laser Amber',
          filePath: 'alb-a/tracks/04_laser_amber.flac',
          mimeType: 'audio/flac',
          fileSizeBytes: 6900000,
          sha256: 'a4',
          durationMs: 215000,
        ),
        Track(
          id: 'tr-5',
          albumId: 'alb-a',
          trackNumber: 5,
          title: 'Midnight Spindle',
          filePath: 'alb-a/tracks/05_midnight_spindle.flac',
          mimeType: 'audio/flac',
          fileSizeBytes: 7200000,
          sha256: 'a5',
          durationMs: 230000,
        ),
        Track(
          id: 'tr-6',
          albumId: 'alb-a',
          trackNumber: 6,
          title: 'Final Lead-Out',
          filePath: 'alb-a/tracks/06_final_lead_out.flac',
          mimeType: 'audio/flac',
          fileSizeBytes: 5800000,
          sha256: 'a6',
          durationMs: 195000,
        ),
      ],
    );

    final bArtist = Artist(
      id: 'art-b',
      name: 'Bjorkholm Trio',
      sortKey: 'bjorkholm trio',
      createdAt: now,
      albumCount: 1,
    );
    final bAlbum = Album(
      id: 'alb-b',
      artistId: 'art-b',
      artistName: 'Bjorkholm Trio',
      title: 'Nordic Wire',
      releaseYear: 2021,
      sourceType: AlbumSourceType.burnedCd,
      burnedFromName: "Maya's Pixel",
      contentFingerprint: 'fp-b',
      totalBytes: 38 * 1024 * 1024,
      createdAt: now,
      trackCount: 4,
    );
    burnedDetail = AlbumDetail(
      artist: bArtist,
      album: bAlbum,
      tracks: const [
        Track(
          id: 'tr-b1',
          albumId: 'alb-b',
          trackNumber: 1,
          title: 'Ice Harbor',
          filePath: 'alb-b/tracks/01_ice_harbor.mp3',
          mimeType: 'audio/mpeg',
          fileSizeBytes: 9200000,
          sha256: 'b1',
          durationMs: 245000,
        ),
        Track(
          id: 'tr-b2',
          albumId: 'alb-b',
          trackNumber: 2,
          title: 'Fjord Static',
          filePath: 'alb-b/tracks/02_fjord_static.mp3',
          mimeType: 'audio/mpeg',
          fileSizeBytes: 8700000,
          sha256: 'b2',
          durationMs: 210000,
        ),
      ],
    );

    final mArtist = Artist(
      id: 'art-m',
      name: 'The Midnight Press',
      sortKey: 'midnight press',
      createdAt: now,
      albumCount: 1,
    );
    final mAlbum = Album(
      id: 'alb-m',
      artistId: 'art-m',
      artistName: 'The Midnight Press',
      title: 'Late Night Splices Vol. 1',
      releaseYear: 2026,
      sourceType: AlbumSourceType.custom,
      contentFingerprint: 'fp-m',
      totalBytes: 29 * 1024 * 1024,
      createdAt: now,
      trackCount: 3,
    );
    customDetail = AlbumDetail(
      artist: mArtist,
      album: mAlbum,
      tracks: const [
        Track(
          id: 'tr-m1',
          albumId: 'alb-m',
          trackNumber: 1,
          title: 'Intro Flip (Cut 1)',
          filePath: 'alb-m/tracks/01_intro_flip.m4a',
          mimeType: 'audio/mp4',
          fileSizeBytes: 5400000,
          sha256: 'm1',
          durationMs: 132000,
        ),
        Track(
          id: 'tr-m2',
          albumId: 'alb-m',
          trackNumber: 2,
          title: 'Subway Loop',
          filePath: 'alb-m/tracks/02_subway_loop.wav',
          mimeType: 'audio/wav',
          fileSizeBytes: 11200000,
          sha256: 'm2',
          durationMs: 196000,
        ),
      ],
    );

    final zArtist = Artist(
      id: 'art-z',
      name: 'Zero Signal',
      sortKey: 'zero signal',
      createdAt: now,
      albumCount: 1,
    );
    final zAlbum = Album(
      id: 'alb-z',
      artistId: 'art-z',
      artistName: 'Zero Signal',
      title: 'Subterranean Dub',
      releaseYear: 2019,
      sourceType: AlbumSourceType.imported,
      contentFingerprint: 'fp-z',
      totalBytes: 51 * 1024 * 1024,
      createdAt: now,
      trackCount: 8,
    );

    sections = [
      ArtistShelfSection(artist: aArtist, albums: [aAlbum]),
      ArtistShelfSection(artist: bArtist, albums: [bAlbum]),
      ArtistShelfSection(artist: mArtist, albums: [mAlbum]),
      ArtistShelfSection(artist: zArtist, albums: [zAlbum]),
    ];

    allDetails = [sampleDetail, burnedDetail, customDetail];
  });

  Future<void> capturePng(
    WidgetTester tester,
    GlobalKey captureKey,
    String filename,
  ) async {
    await tester.runAsync(() async {
      final context = captureKey.currentContext!;
      final boundary = context.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2.0);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      File(p.join(_galleryOutputDir, filename))
          .writeAsBytesSync(byteData!.buffer.asUint8List());
    });
  }

  void configurePhoneViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(824, 1830);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  Future<void> pumpAndCapture(
    WidgetTester tester, {
    required String filename,
    required Widget child,
    List<Override> overrides = const [],
  }) async {
    configurePhoneViewport(tester);
    final captureKey = GlobalKey();
    Widget app = MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: _galleryTheme(),
      builder: (context, navChild) => RepaintBoundary(
        key: captureKey,
        child: navChild ?? const SizedBox.shrink(),
      ),
      home: child,
    );
    if (overrides.isNotEmpty) {
      app = ProviderScope(overrides: overrides, child: app);
    }
    await tester.pumpWidget(app);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await capturePng(tester, captureKey, filename);
  }

  group('BurnDrop UI Design Gallery Capture', skip: skipGallery, () {
    testWidgets('01 Shelf Empty', (tester) async {
      await pumpAndCapture(
        tester,
        filename: '01_shelf_empty.png',
        child: Scaffold(
          backgroundColor: BurnColors.cabinetBg,
          body: Stack(
            children: [
              Positioned.fill(
                child: CdShelfView(
                  sections: const [],
                  settings: const AppSettings(),
                  showInlineNavActions: false,
                  onOpenAlbum: (_) {},
                  onQuickBurnAlbum: (_) {},
                  onOpenReceive: () {},
                  onOpenImport: () {},
                  onOpenSettings: () {},
                  onLoadSampleAlbums: () {},
                  onOpenPlaylists: () {},
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: FloatingBottomDock(
                  showBottomNav: true,
                  selectedIndex: 0,
                  onDestinationSelected: (_) {},
                  playback: const BurnPlaybackState(),
                  isCollapsed: false,
                  onTogglePlayPause: () {},
                  onSkipPrevious: () {},
                  onSkipNext: () {},
                  onOpenNowPlaying: () {},
                ),
              ),
            ],
          ),
        ),
      );
    });

    testWidgets('02 Shelf Populated + MiniPlayer', (tester) async {
      final playbackState = BurnPlaybackState(
        status: PlaybackStatus.playing,
        album: sampleDetail.album,
        queue: sampleDetail.tracks,
        currentIndex: 2,
        position: const Duration(minutes: 1, seconds: 42),
        duration: const Duration(minutes: 4, seconds: 2),
      );

      await pumpAndCapture(
        tester,
        filename: '02_shelf_populated.png',
        child: Scaffold(
          backgroundColor: BurnColors.cabinetBg,
          body: Stack(
            children: [
              Positioned.fill(
                child: CdShelfView(
                  sections: sections,
                  settings: const AppSettings(),
                  showInlineNavActions: false,
                  bottomInset: BurnLayout.floatingNavHeight +
                      BurnLayout.floatingNavBottomGap +
                      BurnSpace.s150 +
                      BurnLayout.miniPlayerHeight +
                      BurnSpace.s200,
                  onOpenAlbum: (_) {},
                  onQuickBurnAlbum: (_) {},
                  onOpenReceive: () {},
                  onOpenImport: () {},
                  onOpenSettings: () {},
                  onLoadSampleAlbums: () {},
                  onOpenPlaylists: () {},
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: FloatingBottomDock(
                  showBottomNav: true,
                  selectedIndex: 0,
                  onDestinationSelected: (_) {},
                  playback: playbackState,
                  isCollapsed: false,
                  onTogglePlayPause: () {},
                  onSkipPrevious: () {},
                  onSkipNext: () {},
                  onOpenNowPlaying: () {},
                ),
              ),
            ],
          ),
        ),
      );
    });

    testWidgets('03 Album Detail', (tester) async {
      await pumpAndCapture(
        tester,
        filename: '03_album_detail.png',
        child: AlbumDetailView(
          detail: sampleDetail,
          activeTrackId: 'tr-3',
          isPlaying: true,
          lyricsDownloadedCount: 4,
          onDownloadAlbumLyrics: () {},
          onBurnCopy: () {},
          onPlayTrack: (_) {},
          onDeleteAlbum: () {},
          onEditAlbum: () {},
          onEditTrack: (_) {},
          onAddTrackToPlaylist: (_) {},
          onDeleteTrack: (_) {},
          onReorderTracks: (_) async {},
        ),
      );
    });

    testWidgets('04 Now Playing', (tester) async {
      final playback = _GalleryPlaybackController(
        BurnPlaybackState(
          status: PlaybackStatus.playing,
          album: sampleDetail.album,
          queue: sampleDetail.tracks,
          currentIndex: 2,
          position: const Duration(minutes: 1, seconds: 42),
          duration: const Duration(minutes: 4, seconds: 2),
        ),
      );
      addTearDown(playback.dispose);

      final sampleLyrics = TrackLyrics.parseLrc(
        trackId: sampleDetail.tracks[2].id,
        albumId: sampleDetail.album.id,
        rawLrc: '''
[01:28.00] Streetlights bleeding through the rain
[01:35.00] Amber glow on the dashboard glass
[01:41.00] Cross the neon overpass tonight
[01:48.00] Tape reels spinning soft and low
[01:55.00] Static fades into the skyline
''',
      );

      await pumpAndCapture(
        tester,
        filename: '04_now_playing.png',
        child: NowPlayingView(
          state: playback.currentState,
          controller: playback,
          lyrics: sampleLyrics,
          onClose: () {},
          onBurnAlbum: (_) {},
          onDownloadLyrics: () {},
          onEditLyrics: () {},
          onSeekToLyric: (_) {},
        ),
      );
    });

    testWidgets('05 Burn Send Ready', (tester) async {
      final snap = BurnUiSnapshot(
        phase: TransferState.readyToBurn,
        isSending: true,
        albumId: sampleDetail.album.id,
        albumTitle: sampleDetail.album.title,
        artistName: sampleDetail.artist.name,
        trackCount: sampleDetail.tracks.length,
        totalBytes: sampleDetail.album.totalBytes,
        qrPayload: 'burndrop://v1?sid=1234',
        peers: [
          DiscoveredPeer(
            peerId: 'peer-1',
            displayName: "Maya's Pixel 10 Pro",
            os: TransportOs.android,
            role: TransportRole.receive,
            capabilitiesMask: 15,
            sessionNonceHex: 'abcd',
            transportHint: TransportHint.mdns,
            rssi: -42,
            distanceMeters: 0.4,
            lanHost: '192.168.1.44',
            lanPort: 45454,
          ),
        ],
      );

      await pumpAndCapture(
        tester,
        filename: '05_burn_send_ready.png',
        child: _buildBurnView(snap),
      );
    });

    testWidgets('06 Burn Sending Active', (tester) async {
      const snap = BurnUiSnapshot(
        phase: TransferState.burning,
        isSending: true,
        albumId: 'alb-a',
        albumTitle: 'Cassette Horizons',
        artistName: 'Analog Drift',
        trackCount: 6,
        totalBytes: 44040192,
        peerName: "Maya's Pixel 10 Pro",
        triggerTier: 'UWB + Wi-Fi Direct',
        distanceMeters: 0.08,
        transportLabel: 'Wi-Fi Aware / TCP',
        sasCode: '482-917',
        currentTrackTitle: '03. Neon Overpass',
        progress: TransferProgressSnapshot(
          totalBytes: 44040192,
          transferredBytes: 27304919,
          currentFileIndex: 2,
          fileCount: 6,
          currentTrackTitle: '03. Neon Overpass',
          currentFileBytes: 4200000,
          currentFileSize: 8100000,
          bytesPerSecond: 19293798,
        ),
      );

      await pumpAndCapture(
        tester,
        filename: '06_burn_sending_active.png',
        child: _buildBurnView(snap),
      );
    });

    testWidgets('07 Receive CD Ready', (tester) async {
      final snap = BurnUiSnapshot(
        phase: TransferState.readyToReceive,
        isSending: false,
        peers: [
          DiscoveredPeer(
            peerId: 'peer-2',
            displayName: "Luke's Pixel 11 Pro XL",
            os: TransportOs.android,
            role: TransportRole.send,
            capabilitiesMask: 15,
            sessionNonceHex: 'ef01',
            transportHint: TransportHint.wifiDirect,
            rssi: -38,
            distanceMeters: 0.25,
          ),
        ],
      );

      await pumpAndCapture(
        tester,
        filename: '07_receive_cd_ready.png',
        child: Scaffold(
          backgroundColor: BurnColors.cabinetBg,
          body: Stack(
            children: [
              Positioned.fill(
                child: TransferHubView(
                  activeSection: TransferHubSection.receive,
                  onSectionChanged: (_) {},
                  shelfSections: sections,
                  onSendAlbum: (_) {},
                  onOpenScanQr: () {},
                  bottomInset: BurnLayout.floatingNavHeight +
                      BurnLayout.floatingNavBottomGap +
                      BurnSpace.s150,
                  receiveBody: _buildEmbeddedBurnView(snap),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: _galleryReceiveBottomNav(),
              ),
            ],
          ),
        ),
      );
    });

    testWidgets('08 Receive Incoming Offer', (tester) async {
      const snap = BurnUiSnapshot(
        phase: TransferState.transportNegotiation,
        isSending: false,
        albumTitle: 'Nordic Wire',
        artistName: 'Bjorkholm Trio',
        trackCount: 4,
        totalBytes: 39845888,
        peerName: "Maya's Pixel 10 Pro",
        sasCode: '719-304',
        pendingOffer: AlbumOfferManifest(
          sessionId: 'sess-99',
          artistName: 'Bjorkholm Trio',
          albumTitle: 'Nordic Wire',
          releaseYear: 2021,
          burnedFromName: "Maya's Pixel 10 Pro",
          contentFingerprint: 'fp-offer',
          tracks: [
            AlbumOfferTrack(
              index: 0,
              title: 'Ice Harbor',
              mimeType: 'audio/flac',
              sizeBytes: 12000000,
              sha256:
                  'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
            ),
          ],
        ),
      );

      await pumpAndCapture(
        tester,
        filename: '08_receive_incoming_offer.png',
        child: _buildBurnView(snap),
      );
    });

    testWidgets('09 Playlists List', (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('burndrop_gal_pl_');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final storage = LibraryStorage(
        libraryRoot: Directory(p.join(tempDir.path, 'library')),
        incomingRoot: Directory(p.join(tempDir.path, 'incoming')),
      );
      final plRepo = _GalleryPlaylistRepository(allDetails);
      addTearDown(plRepo.dispose);
      final playback = InMemoryPlaybackController();
      addTearDown(playback.dispose);

      await pumpAndCapture(
        tester,
        filename: '09_playlists_list.png',
        overrides: [
          libraryStorageProvider.overrideWithValue(storage),
          playlistRepositoryProvider.overrideWithValue(plRepo),
          playbackControllerProvider.overrideWithValue(playback),
        ],
        child: Scaffold(
          backgroundColor: BurnColors.cabinetBg,
          body: Stack(
            children: [
              const Positioned.fill(child: PlaylistsView()),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: FloatingBottomDock(
                  showBottomNav: true,
                  selectedIndex: 1,
                  onDestinationSelected: (_) {},
                  playback: const BurnPlaybackState(),
                  isCollapsed: false,
                  onTogglePlayPause: () {},
                  onSkipPrevious: () {},
                  onSkipNext: () {},
                  onOpenNowPlaying: () {},
                ),
              ),
            ],
          ),
        ),
      );
    });

    testWidgets('10 Playlist Detail', (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('burndrop_gal_pld_');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final storage = LibraryStorage(
        libraryRoot: Directory(p.join(tempDir.path, 'library')),
        incomingRoot: Directory(p.join(tempDir.path, 'incoming')),
      );
      final plRepo = _GalleryPlaylistRepository(allDetails);
      addTearDown(plRepo.dispose);
      final playback = InMemoryPlaybackController();
      addTearDown(playback.dispose);

      await pumpAndCapture(
        tester,
        filename: '10_playlist_detail.png',
        overrides: [
          libraryStorageProvider.overrideWithValue(storage),
          playlistRepositoryProvider.overrideWithValue(plRepo),
          playbackControllerProvider.overrideWithValue(playback),
        ],
        child: const PlaylistDetailView(playlistId: 'pl-1'),
      );
    });

    testWidgets('11 Custom Album Studio', (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('burndrop_gal_ca_');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final storage = LibraryStorage(
        libraryRoot: Directory(p.join(tempDir.path, 'library')),
        incomingRoot: Directory(p.join(tempDir.path, 'incoming')),
      );
      final libRepo = InMemoryLibraryRepository();
      addTearDown(libRepo.dispose);

      await pumpAndCapture(
        tester,
        filename: '11_custom_album_studio.png',
        overrides: [
          libraryRepositoryProvider.overrideWithValue(libRepo),
          libraryStorageProvider.overrideWithValue(storage),
        ],
        child: const CustomAlbumCreatorScreen(),
      );
    });

    testWidgets('12 Audio Splicer', (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('burndrop_gal_sp_');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final storage = LibraryStorage(
        libraryRoot: Directory(p.join(tempDir.path, 'library')),
        incomingRoot: Directory(p.join(tempDir.path, 'incoming')),
      );
      final fakeStudio = _GalleryStudioService(storage: storage);

      await pumpAndCapture(
        tester,
        filename: '12_audio_splicer.png',
        overrides: [
          libraryStorageProvider.overrideWithValue(storage),
          audioStudioServiceProvider.overrideWithValue(fakeStudio),
        ],
        child: const AudioSplicerScreen(
          initialFilePath: '/downloads/late_night_youtube_rip.mp3',
        ),
      );
    });

    testWidgets('13 Import & Studio Sheet', (tester) async {
      await _captureModalSheet(
        tester,
        configurePhoneViewport,
        capturePng,
        filename: '13_sheet_import_studio.png',
        sheet: ImportMusicSheet(
          onImportFolder: () {},
          onImportAudioFiles: () {},
          onImportZip: () {},
          onLoadSampleAlbums: () {},
          onCreateCustomAlbum: () {},
          onOpenAudioSplicer: () {},
        ),
      );
    });

    testWidgets('14 Settings Sheet', (tester) async {
      await _captureModalSheet(
        tester,
        configurePhoneViewport,
        capturePng,
        filename: '14_sheet_settings.png',
        sheet: LibrarySettingsSheet(
          settings: const AppSettings(deviceDisplayName: "Luke's Pixel 11 Pro XL"),
          hasSampleAlbums: true,
          isBusySamples: false,
          onToggleIgnoreLeadingThe: (_) {},
          onSaveDeviceName: (_) {},
          onToggleBurnSfx: (_) {},
          onLoadSampleAlbums: () {},
          onRemoveSampleAlbums: () {},
        ),
      );
    });

    testWidgets('15 Album Editor Sheet', (tester) async {
      await _captureModalSheet(
        tester,
        configurePhoneViewport,
        capturePng,
        filename: '15_sheet_album_editor.png',
        sheet: AlbumEditorSheet(
          detail: sampleDetail,
          onSave: (_) async {},
        ),
      );
    });

    testWidgets('16 Track Editor Sheet', (tester) async {
      await _captureModalSheet(
        tester,
        configurePhoneViewport,
        capturePng,
        filename: '16_sheet_track_editor.png',
        sheet: TrackEditorSheet(
          track: sampleDetail.tracks[2],
          onSave: (_) async {},
        ),
      );
    });

    testWidgets('17 Playlist Track Picker Sheet', (tester) async {
      await _captureModalSheet(
        tester,
        configurePhoneViewport,
        capturePng,
        filename: '17_sheet_playlist_picker.png',
        sheet: PlaylistTrackPickerSheet(albums: allDetails),
      );
    });

    testWidgets('18 Duplicate Album Dialog', (tester) async {
      configurePhoneViewport(tester);
      final captureKey = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: _galleryTheme(),
          builder: (context, child) => RepaintBoundary(
            key: captureKey,
            child: child ?? const SizedBox.shrink(),
          ),
          home: Scaffold(
            backgroundColor: BurnColors.cabinetBg,
            body: Center(
              child: DuplicateAlbumDialog(
                albumTitle: 'Cassette Horizons',
                artistName: 'Analog Drift',
                senderName: "Maya's Pixel 10 Pro",
                trackCount: 6,
                onSelected: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await capturePng(tester, captureKey, '18_dialog_duplicate_album.png');
    });

    testWidgets('19 Transfer Hub Send Section', (tester) async {
      await pumpAndCapture(
        tester,
        filename: '19_transfer_send_section.png',
        child: Scaffold(
          backgroundColor: BurnColors.cabinetBg,
          body: Stack(
            children: [
              Positioned.fill(
                child: TransferHubView(
                  activeSection: TransferHubSection.send,
                  onSectionChanged: (_) {},
                  shelfSections: sections,
                  onSendAlbum: (_) {},
                  bottomInset: BurnLayout.floatingNavHeight +
                      BurnLayout.floatingNavBottomGap +
                      BurnSpace.s150,
                  receiveBody: const SizedBox.shrink(),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: _galleryReceiveBottomNav(),
              ),
            ],
          ),
        ),
      );
    });

    testWidgets('20 Album Context Menu Sheet', (tester) async {
      await _captureModalSheet(
        tester,
        configurePhoneViewport,
        capturePng,
        filename: '20_sheet_album_context_menu.png',
        sheet: AlbumContextMenuSheet(
          album: sampleDetail.album,
          onEditAlbum: () {},
          onBurnAlbum: () {},
          onDownloadLyrics: () {},
          onPlayAlbum: () {},
          onDeleteAlbum: () {},
        ),
      );
    });

    testWidgets('21 Lyrics & Song Editor Sheet', (tester) async {
      final sampleLyrics = TrackLyrics.parseLrc(
        trackId: sampleDetail.tracks[2].id,
        albumId: sampleDetail.album.id,
        rawLrc: '''
[01:28.00] Streetlights bleeding through the rain
[01:35.00] Amber glow on the dashboard glass
[01:41.00] Cross the neon overpass tonight
[01:48.00] Tape reels spinning soft and low
[01:55.00] Static fades into the skyline
''',
      );

      await _captureModalSheet(
        tester,
        configurePhoneViewport,
        capturePng,
        filename: '21_sheet_lyrics_editor.png',
        sheet: LyricsEditorSheet(
          track: sampleDetail.tracks[2],
          album: sampleDetail.album,
          initialLyrics: sampleLyrics,
          currentPlaybackPosition: const Duration(minutes: 1, seconds: 42),
          initialStartLineIndex: 1,
          initialEndLineIndex: 3,
          onSave: (_) async {},
          onDownload: () async => sampleLyrics,
          onEditSongFromLyrics: (_, _, _) {},
        ),
      );
    });

    testWidgets('22 Shelf Scrolled + Morphed Dock', (tester) async {
      final playbackState = BurnPlaybackState(
        status: PlaybackStatus.playing,
        album: sampleDetail.album,
        queue: sampleDetail.tracks,
        currentIndex: 2,
        position: const Duration(minutes: 1, seconds: 42),
        duration: const Duration(minutes: 4, seconds: 2),
      );

      await pumpAndCapture(
        tester,
        filename: '22_shelf_scrolled_morphed_dock.png',
        child: Scaffold(
          backgroundColor: BurnColors.cabinetBg,
          body: Stack(
            children: [
              Positioned.fill(
                child: CdShelfView(
                  sections: sections,
                  settings: const AppSettings(),
                  showInlineNavActions: false,
                  bottomInset: BurnLayout.floatingNavHeight +
                      BurnLayout.floatingNavBottomGap +
                      BurnSpace.s150,
                  onOpenAlbum: (_) {},
                  onQuickBurnAlbum: (_) {},
                  onOpenReceive: () {},
                  onOpenImport: () {},
                  onOpenSettings: () {},
                  onLoadSampleAlbums: () {},
                  onOpenPlaylists: () {},
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: FloatingBottomDock(
                  showBottomNav: true,
                  selectedIndex: 0,
                  onDestinationSelected: (_) {},
                  playback: playbackState,
                  isCollapsed: true,
                  onTogglePlayPause: () {},
                  onSkipPrevious: () {},
                  onSkipNext: () {},
                  onOpenNowPlaying: () {},
                ),
              ),
            ],
          ),
        ),
      );
    });
  });
}

Widget _buildEmbeddedBurnView(BurnUiSnapshot snapshot) {
  return BurnSessionView(
    embedded: true,
    snapshot: snapshot,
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
    onToggleAutoAccept: (_) {},
    onEnableOffGridHotspot: () {},
    onPlayCompletedAlbum: (_) {},
    onViewInShelf: () {},
    onBurnAnother: () {},
  );
}

Widget _galleryReceiveBottomNav() {
  return FloatingBottomDock(
    showBottomNav: true,
    selectedIndex: 2,
    onDestinationSelected: (_) {},
    playback: const BurnPlaybackState(),
    isCollapsed: false,
    onTogglePlayPause: () {},
    onSkipPrevious: () {},
    onSkipNext: () {},
    onOpenNowPlaying: () {},
  );
}

Widget _buildBurnView(BurnUiSnapshot snapshot) {
  return BurnSessionView(
    snapshot: snapshot,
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
    onToggleAutoAccept: (_) {},
    onEnableOffGridHotspot: () {},
    onPlayCompletedAlbum: (_) {},
    onViewInShelf: () {},
    onBurnAnother: () {},
  );
}

Future<void> _captureModalSheet(
  WidgetTester tester,
  void Function(WidgetTester) configureViewport,
  Future<void> Function(WidgetTester, GlobalKey, String) capturePng, {
  required String filename,
  required Widget sheet,
}) async {
  configureViewport(tester);
  final captureKey = GlobalKey();
  late BuildContext hostContext;
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: _galleryTheme(),
      builder: (context, child) => RepaintBoundary(
        key: captureKey,
        child: child ?? const SizedBox.shrink(),
      ),
      home: Scaffold(
        backgroundColor: BurnColors.cabinetBg,
        appBar: AppBar(title: const Text('BURNDROP')),
        body: Builder(
          builder: (ctx) {
            hostContext = ctx;
            return const SizedBox.expand();
          },
        ),
      ),
    ),
  );
  await tester.pump();
  unawaited(
    showModalBottomSheet<void>(
      context: hostContext,
      isScrollControlled: true,
      builder: (_) => sheet,
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await capturePng(tester, captureKey, filename);
}

class _GalleryPlaybackController implements PlaybackController {
  _GalleryPlaybackController(this._state);

  final BurnPlaybackState _state;
  final _ctrl = StreamController<BurnPlaybackState>.broadcast();

  @override
  BurnPlaybackState get currentState => _state;

  @override
  Stream<BurnPlaybackState> get stateStream => _ctrl.stream;

  @override
  Future<void> playAlbum(AlbumDetail detail, {int initialTrackIndex = 0}) async {}

  @override
  Future<void> playPlaylist(
    PlaylistDetail detail, {
    int initialTrackIndex = 0,
  }) async {}

  @override
  Future<void> play() async {}

  @override
  Future<void> pause() async {}

  @override
  Future<void> togglePlayPause() async {}

  @override
  Future<void> seek(Duration position) async {}

  @override
  Future<void> skipToNext() async {}

  @override
  Future<void> skipToPrevious() async {}

  @override
  Future<void> skipToQueueIndex(int index) async {}

  @override
  Future<void> stop() async {}

  void dispose() => unawaited(_ctrl.close());
}

class _GalleryStudioService extends AudioStudioService {
  _GalleryStudioService({required super.storage});

  @override
  Future<StudioAudioAnalysis> analyzeFile(
    String filePath, {
    int bucketCount = 120,
  }) async {
    final peaks = List<double>.generate(bucketCount, (i) {
      final t = i / bucketCount;
      final beat = ((i * 7) % 13) / 13.0;
      return (0.18 + 0.55 * beat + 0.22 * (1 - (2 * t - 1).abs()))
          .clamp(0.12, 0.96);
    });
    return StudioAudioAnalysis(
      durationMs: 248000,
      sampleRate: 44100,
      channels: 2,
      waveformPeaks: peaks,
    );
  }
}

class _GalleryPlaylistRepository implements PlaylistRepository {
  _GalleryPlaylistRepository(List<AlbumDetail> albums) {
    final now = DateTime.utc(2026, 12, 1);
    final pl1 = Playlist(
      id: 'pl-1',
      name: 'Late Night Drive',
      description: 'Cross-album moody cuts for highway cruising',
      trackCount: 3,
      createdAt: now,
      updatedAt: now,
    );
    final pl2 = Playlist(
      id: 'pl-2',
      name: 'Studio Splices & Flips',
      description: 'Custom cuts and friend-burned favorites',
      trackCount: 4,
      createdAt: now,
      updatedAt: now,
    );
    _playlists = [pl1, pl2];
    _entries = {
      'pl-1': [
        PlaylistTrackEntry(
          entryId: 'pe-1',
          playlistId: 'pl-1',
          position: 0,
          addedAt: now,
          track: albums[0].tracks[2],
          albumTitle: albums[0].album.title,
          artistName: albums[0].artist.name,
        ),
        PlaylistTrackEntry(
          entryId: 'pe-2',
          playlistId: 'pl-1',
          position: 1,
          addedAt: now,
          track: albums[1].tracks[0],
          albumTitle: albums[1].album.title,
          artistName: albums[1].artist.name,
        ),
        PlaylistTrackEntry(
          entryId: 'pe-3',
          playlistId: 'pl-1',
          position: 2,
          addedAt: now,
          track: albums[2].tracks[1],
          albumTitle: albums[2].album.title,
          artistName: albums[2].artist.name,
        ),
      ],
    };
  }

  late final List<Playlist> _playlists;
  late final Map<String, List<PlaylistTrackEntry>> _entries;
  final _ctrl = StreamController<void>.broadcast();

  @override
  Stream<List<Playlist>> watchPlaylists() async* {
    yield _playlists;
    await for (final _ in _ctrl.stream) {
      yield _playlists;
    }
  }

  @override
  Stream<PlaylistDetail?> watchPlaylist(String playlistId) async* {
    yield await getPlaylist(playlistId);
    await for (final _ in _ctrl.stream) {
      yield await getPlaylist(playlistId);
    }
  }

  @override
  Future<PlaylistDetail?> getPlaylist(String playlistId) async {
    final pl = _playlists.where((p) => p.id == playlistId).firstOrNull;
    if (pl == null) return null;
    return PlaylistDetail(
      playlist: pl,
      entries: _entries[playlistId] ?? const [],
    );
  }

  @override
  Future<Playlist> createPlaylist({
    required String name,
    String? description,
  }) async =>
      _playlists.first;

  @override
  Future<Playlist> updatePlaylist(
    String playlistId, {
    required String name,
    String? description,
  }) async =>
      _playlists.first;

  @override
  Future<void> deletePlaylist(String playlistId) async {}

  @override
  Future<void> addTracksToPlaylist(
    String playlistId,
    List<String> trackIds,
  ) async {}

  @override
  Future<void> removeTrackFromPlaylist(String entryId) async {}

  @override
  Future<void> reorderPlaylistTracks(
    String playlistId,
    List<String> orderedEntryIds,
  ) async {}

  void dispose() => unawaited(_ctrl.close());
}
