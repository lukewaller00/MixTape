import 'dart:async';
import 'dart:io';

import 'package:burndrop/app/app.dart';
import 'package:burndrop/app/providers.dart';
import 'package:burndrop/core/models/models.dart';
import 'package:burndrop/core/storage/library_storage.dart';
import 'package:burndrop/core/theme/theme.dart';
import 'package:burndrop/features/burn/presentation/transfer_hub_screen.dart';
import 'package:burndrop/features/import/sample_album_generator.dart';
import 'package:burndrop/features/library/album_detail_view.dart';
import 'package:burndrop/features/library/cd_shelf_view.dart';
import 'package:burndrop/features/library/widgets/library_sheets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'ui_test_fakes.dart';

class _InstantSampleAlbumGenerator extends SampleAlbumGenerator {
  _InstantSampleAlbumGenerator({
    required this.inMemoryRepo,
    required super.storage,
  }) : super(libraryRepository: inMemoryRepo, trackDurationSeconds: 1);

  final InMemoryLibraryRepository inMemoryRepo;

  @override
  Future<SampleLoadResult> loadSampleAlbums({
    SampleLoadProgressCallback? onProgress,
  }) async {
    final samples = buildInMemorySampleAlbums();
    inMemoryRepo.seedAlbums(samples);
    return SampleLoadResult(
      addedAlbums: samples.map((s) => s.album).toList(),
      skippedCount: 0,
    );
  }
}

ArtistShelfSection _section({
  required String id,
  required String artistName,
  required String albumTitle,
  required int year,
  bool ignoreLeadingThe = true,
  bool isBurnedCd = false,
  String? burnedFromName,
}) {
  final sortKey = computeArtistSortKey(
    artistName,
    ignoreLeadingThe: ignoreLeadingThe,
  );
  final created = DateTime.utc(2026, 2, 14);
  final artist = Artist(
    id: 'art-$id',
    name: artistName,
    sortKey: sortKey,
    createdAt: created,
    albumCount: 1,
  );
  final album = Album(
    id: 'alb-$id',
    artistId: artist.id,
    artistName: artistName,
    title: albumTitle,
    releaseYear: year,
    sourceType: isBurnedCd ? AlbumSourceType.burnedCd : AlbumSourceType.imported,
    burnedFromName: burnedFromName,
    burnedAt: isBurnedCd ? created : null,
    contentFingerprint: id.padRight(64, '0'),
    totalBytes: 3175332,
    createdAt: created,
    trackCount: 3,
  );
  return ArtistShelfSection(artist: artist, albums: [album]);
}

void main() {
  group('A–Z CD Shelf & Spine Scrubber UI', () {
    testWidgets('Empty shelf displays Load Sample Albums, Import, and Receive CTAs',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      var loadedSamples = false;
      var openedImport = false;
      var openedReceive = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: BurnTheme.dark(),
          home: CdShelfView(
            sections: const [],
            settings: const AppSettings(),
            onOpenAlbum: (_) {},
            onQuickBurnAlbum: (_) {},
            onOpenReceive: () => openedReceive = true,
            onOpenImport: () => openedImport = true,
            onOpenSettings: () {},
            onLoadSampleAlbums: () => loadedSamples = true,
          ),
        ),
      );
      await tester.pump();

      expect(find.text('CD RACK EMPTY'), findsOneWidget);
      expect(find.byKey(const Key('empty_load_samples_btn')), findsOneWidget);
      expect(find.byKey(const Key('empty_import_music_btn')), findsOneWidget);
      expect(find.byKey(const Key('empty_receive_cd_btn')), findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key('empty_load_samples_btn')));
      await tester.tap(find.byKey(const Key('empty_load_samples_btn')));
      expect(loadedSamples, isTrue);

      await tester.ensureVisible(find.byKey(const Key('empty_import_music_btn')));
      await tester.tap(find.byKey(const Key('empty_import_music_btn')));
      expect(openedImport, isTrue);

      await tester.ensureVisible(find.byKey(const Key('empty_receive_cd_btn')));
      await tester.tap(find.byKey(const Key('empty_receive_cd_btn')));
      expect(openedReceive, isTrue);
    });

    testWidgets('Shelf renders A–Z artist ordering, CD-R provenance badge, and # at bottom',
        (tester) async {
      final sections = [
        _section(
          id: '1',
          artistName: 'Analog Drift',
          albumTitle: 'Cassette Horizons',
          year: 1998,
        ),
        _section(
          id: '2',
          artistName: 'Björkholm Trio',
          albumTitle: 'Nordic Static',
          year: 2004,
        ),
        _section(
          id: '3',
          artistName: 'The Midnight Press',
          albumTitle: 'Late Night FM',
          year: 2019,
          isBurnedCd: true,
          burnedFromName: "Maya's Pixel",
        ),
        _section(
          id: '4',
          artistName: 'Zero Signal',
          albumTitle: 'Subway Dubs',
          year: 2023,
        ),
        _section(
          id: '5',
          artistName: '2Pac',
          albumTitle: 'Me Against the World',
          year: 1995,
        ),
      ];

      await tester.binding.setSurfaceSize(const Size(412, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: BurnTheme.dark(),
          home: CdShelfView(
            sections: sections,
            settings: const AppSettings(ignoreLeadingThe: true),
            onOpenAlbum: (_) {},
            onQuickBurnAlbum: (_) {},
            onOpenReceive: () {},
            onOpenImport: () {},
            onOpenSettings: () {},
            onLoadSampleAlbums: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify strict vertical top-to-bottom A–Z ordering with # at bottom
      final yAnalog = tester.getTopLeft(find.text('Analog Drift')).dy;
      final yBjork = tester.getTopLeft(find.text('Björkholm Trio')).dy;
      final yMidnight = tester.getTopLeft(find.text('The Midnight Press')).dy;
      final yZero = tester.getTopLeft(find.text('Zero Signal')).dy;
      final y2Pac = tester.getTopLeft(find.text('2Pac')).dy;

      expect(yAnalog, lessThan(yBjork));
      expect(yBjork, lessThan(yMidnight));
      expect(yMidnight, lessThan(yZero));
      expect(yZero, lessThan(y2Pac));

      // Verify CD-R badge & burned provenance text on The Midnight Press
      expect(find.text('CD-R'), findsOneWidget);
      expect(
        find.textContaining("Burned from Maya's Pixel •"),
        findsOneWidget,
      );
      expect(find.text('A–Z (IGNORE "THE")'), findsOneWidget);
    });

    testWidgets('A–Z Spine Scrubber jumps to Z section and shows floating letter bubble',
        (tester) async {
      final sections = [
        _section(
          id: '1',
          artistName: 'Analog Drift',
          albumTitle: 'Cassette Horizons',
          year: 1998,
        ),
        _section(
          id: '2',
          artistName: 'Björkholm Trio',
          albumTitle: 'Nordic Static',
          year: 2004,
        ),
        _section(
          id: '3',
          artistName: 'Daft Signals',
          albumTitle: 'Homework Tape',
          year: 1997,
        ),
        _section(
          id: '4',
          artistName: 'The Midnight Press',
          albumTitle: 'Late Night FM',
          year: 2019,
        ),
        _section(
          id: '5',
          artistName: 'Zero Signal',
          albumTitle: 'Subway Dubs',
          year: 2023,
        ),
      ];

      await tester.binding.setSurfaceSize(const Size(412, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: BurnTheme.dark(),
          home: CdShelfView(
            sections: sections,
            settings: const AppSettings(),
            onOpenAlbum: (_) {},
            onQuickBurnAlbum: (_) {},
            onOpenReceive: () {},
            onOpenImport: () {},
            onOpenSettings: () {},
            onLoadSampleAlbums: () {},
          ),
        ),
      );
      await tester.pump();

      // Initially at top (Analog Drift visible, Zero Signal offscreen below)
      expect(find.text('Analog Drift'), findsOneWidget);

      final scrubber = find.byKey(const Key('az_spine_scrubber'));
      expect(scrubber, findsOneWidget);

      final scrubberBox = tester.getRect(scrubber);
      // Press near bottom of scrubber (Z / # region)
      final gesture = await tester.startGesture(
        Offset(scrubberBox.center.dx, scrubberBox.bottom - 14),
      );
      await tester.pump();

      expect(find.byKey(const Key('spine_scrubber_bubble')), findsOneWidget);
      expect(find.text('Zero Signal'), findsOneWidget);

      await gesture.up();
      await tester.pump();
      expect(find.byKey(const Key('spine_scrubber_bubble')), findsNothing);
    });

    testWidgets('AlbumDetailView promotes Play + Download Lyrics and moves Burn Copy to overflow menu',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      var burnTapped = false;
      var lyricsTapped = false;
      int? playedTrackIndex;
      final created = DateTime.utc(2026, 2, 14);
      final artist = Artist(
        id: 'art-1',
        name: 'The Midnight Press',
        sortKey: 'midnight press',
        createdAt: created,
        albumCount: 1,
      );
      final album = Album(
        id: 'alb-1',
        artistId: artist.id,
        artistName: artist.name,
        title: 'Late Night FM',
        releaseYear: 2019,
        sourceType: AlbumSourceType.burnedCd,
        burnedFromName: "Maya's Pixel",
        burnedAt: created,
        contentFingerprint: 'a' * 64,
        totalBytes: 3175332,
        createdAt: created,
        trackCount: 2,
      );
      final detail = AlbumDetail(
        album: album,
        artist: artist,
        tracks: const [
          Track(
            id: 't-1',
            albumId: 'alb-1',
            discNumber: 1,
            trackNumber: 1,
            title: 'Dead Air',
            durationMs: 12000,
            filePath: 'alb-1/tracks/01_01_dead_air.wav',
            mimeType: 'audio/wav',
            fileSizeBytes: 1058444,
            sha256: 'a',
          ),
          Track(
            id: 't-2',
            albumId: 'alb-1',
            discNumber: 1,
            trackNumber: 2,
            title: 'Tower Lights',
            durationMs: 12000,
            filePath: 'alb-1/tracks/01_02_tower_lights.wav',
            mimeType: 'audio/wav',
            fileSizeBytes: 1058444,
            sha256: 'b',
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: BurnTheme.dark(),
          home: AlbumDetailView(
            detail: detail,
            onBurnCopy: () => burnTapped = true,
            onPlayTrack: (idx) => playedTrackIndex = idx,
            onDeleteAlbum: () {},
            onDownloadAlbumLyrics: () => lyricsTapped = true,
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('album_detail_burn_copy_btn')), findsNothing);
      expect(find.byKey(const Key('album_detail_play_btn')), findsOneWidget);
      expect(find.byKey(const Key('album_detail_lyrics_btn')), findsOneWidget);
      expect(find.byKey(const Key('album_detail_provenance')), findsOneWidget);
      expect(
        find.textContaining("Burned from Maya's Pixel •"),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('album_detail_lyrics_btn')));
      expect(lyricsTapped, isTrue);

      await tester.tap(find.byKey(const Key('album_detail_menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('album_detail_menu_burn')));
      await tester.pumpAndSettle();
      expect(burnTapped, isTrue);

      await tester.scrollUntilVisible(
        find.byKey(const Key('album_track_1')),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.byKey(const Key('album_track_1')));
      expect(playedTrackIndex, 1);
    });

    testWidgets('Shelf long-press invokes context menu handler and AlbumContextMenuSheet exposes Edit & Burn',
        (tester) async {
      final sections = [
        _section(
          id: '1',
          artistName: 'Analog Drift',
          albumTitle: 'Tape Warmup',
          year: 2020,
        ),
        _section(
          id: '2',
          artistName: 'The Midnight Press',
          albumTitle: 'Late Night FM',
          year: 2019,
        ),
      ];
      final targetAlbum = sections.first.albums.first;
      Album? longPressed;

      await tester.pumpWidget(
        MaterialApp(
          theme: BurnTheme.dark(),
          home: CdShelfView(
            sections: sections,
            settings: const AppSettings(),
            onOpenAlbum: (_) {},
            onQuickBurnAlbum: (_) {},
            onAlbumLongPress: (alb) => longPressed = alb,
            onOpenReceive: () {},
            onOpenImport: () {},
            onOpenSettings: () {},
            onLoadSampleAlbums: () {},
          ),
        ),
      );
      await tester.pump();

      await tester.longPress(find.byKey(Key('album_card_${targetAlbum.id}')));
      expect(longPressed?.id, targetAlbum.id);

      var editTapped = false;
      var burnTapped = false;
      BuildContext? hostCtx;
      await tester.pumpWidget(
        MaterialApp(
          theme: BurnTheme.dark(),
          home: Scaffold(
            body: Builder(
              builder: (ctx) {
                hostCtx = ctx;
                return const SizedBox.expand();
              },
            ),
          ),
        ),
      );

      unawaited(
        showModalBottomSheet<void>(
          context: hostCtx!,
          isScrollControlled: true,
          builder: (_) => AlbumContextMenuSheet(
            album: targetAlbum,
            onEditAlbum: () => editTapped = true,
            onBurnAlbum: () => burnTapped = true,
            onDownloadLyrics: () {},
            onPlayAlbum: () {},
            onDeleteAlbum: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('album_context_edit_btn')), findsOneWidget);
      expect(find.byKey(const Key('album_context_burn_btn')), findsOneWidget);
      await tester.tap(find.byKey(const Key('album_context_edit_btn')));
      await tester.pumpAndSettle();
      expect(editTapped, isTrue);

      unawaited(
        showModalBottomSheet<void>(
          context: hostCtx!,
          isScrollControlled: true,
          builder: (_) => AlbumContextMenuSheet(
            album: targetAlbum,
            onEditAlbum: () => editTapped = true,
            onBurnAlbum: () => burnTapped = true,
            onDownloadLyrics: () {},
            onPlayAlbum: () {},
            onDeleteAlbum: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('album_context_burn_btn')));
      await tester.pumpAndSettle();
      expect(burnTapped, isTrue);
    });

    testWidgets('TransferHubView switches cleanly between Receive and Send sections and filters albums',
        (tester) async {
      final sections = [
        _section(
          id: '1',
          artistName: 'Analog Drift',
          albumTitle: 'Tape Warmup',
          year: 2020,
        ),
        _section(
          id: '2',
          artistName: 'The Midnight Press',
          albumTitle: 'Late Night FM',
          year: 2019,
        ),
      ];
      var section = TransferHubSection.receive;
      Album? sentAlbum;

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (ctx, setState) => MaterialApp(
            theme: BurnTheme.dark(),
            home: TransferHubView(
              activeSection: section,
              onSectionChanged: (next) => setState(() => section = next),
              receiveBody: const Center(child: Text('RECEIVE BODY')),
              shelfSections: sections,
              onSendAlbum: (alb) => sentAlbum = alb,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('RECEIVE BODY'), findsOneWidget);
      expect(find.byKey(const Key('transfer_hub_send_segment')), findsOneWidget);

      await tester.tap(find.byKey(const Key('transfer_hub_send_segment')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('transfer_send_section')), findsOneWidget);
      expect(find.text('Late Night FM'), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('transfer_send_search')),
        'Late Night',
      );
      await tester.pump();
      expect(find.text('Late Night FM'), findsOneWidget);
      expect(find.text('Tape Warmup'), findsNothing);

      final lateNight = sections
          .expand((s) => s.albums)
          .firstWhere((a) => a.title == 'Late Night FM');
      await tester.tap(find.byKey(Key('transfer_send_album_${lateNight.id}')));
      expect(sentAlbum?.id, lateNight.id);
    });

    testWidgets('LibrarySettingsSheet toggles Ignore leading "The" and Burn SFX',
        (tester) async {
      bool? ignoreTheResult;
      bool? sfxResult;
      String? savedName;

      await tester.pumpWidget(
        MaterialApp(
          theme: BurnTheme.dark(),
          home: Scaffold(
            body: LibrarySettingsSheet(
              settings: const AppSettings(
                ignoreLeadingThe: true,
                deviceDisplayName: 'Pixel 9 Pro',
                burnSfxEnabled: true,
              ),
              hasSampleAlbums: true,
              isBusySamples: false,
              onToggleIgnoreLeadingThe: (v) => ignoreTheResult = v,
              onSaveDeviceName: (n) => savedName = n,
              onToggleBurnSfx: (v) => sfxResult = v,
              onLoadSampleAlbums: () {},
              onRemoveSampleAlbums: () {},
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('settings_ignore_the_switch')));
      await tester.pump();
      expect(ignoreTheResult, isFalse);

      await tester.tap(find.byKey(const Key('settings_burn_sfx_switch')));
      await tester.pump();
      expect(sfxResult, isFalse);

      await tester.enterText(
        find.byKey(const Key('settings_device_name_field')),
        "Maya's Pixel",
      );
      await tester.tap(find.byKey(const Key('settings_save_name_btn')));
      await tester.pump();
      expect(savedName, "Maya's Pixel");
    });

    testWidgets('End-to-end Riverpod BurnDropApp: Load Sample Albums, A–Z sort & "The" toggle',
        (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('burndrop_ui_test_');
      final storage = LibraryStorage(
        libraryRoot: Directory('${tempDir.path}/library')..createSync(recursive: true),
        incomingRoot: Directory('${tempDir.path}/incoming')..createSync(recursive: true),
      );
      final libraryRepo = InMemoryLibraryRepository();
      final settingsRepo = InMemorySettingsRepository()
        ..onIgnoreTheChanged = (v) {
          libraryRepo.rebuildSortKeys(ignoreLeadingThe: v);
        };
      final sessionRepo = InMemoryTransferSessionRepository();

      addTearDown(() {
        libraryRepo.dispose();
        settingsRepo.dispose();
        sessionRepo.dispose();
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      await tester.binding.setSurfaceSize(const Size(412, 1300));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            libraryStorageProvider.overrideWithValue(storage),
            libraryRepositoryProvider.overrideWithValue(libraryRepo),
            settingsRepositoryProvider.overrideWithValue(settingsRepo),
            transferSessionRepositoryProvider.overrideWithValue(sessionRepo),
            sampleAlbumGeneratorProvider.overrideWithValue(
              _InstantSampleAlbumGenerator(
                inMemoryRepo: libraryRepo,
                storage: storage,
              ),
            ),
          ],
          child: const BurnDropApp(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Starts on empty shelf with Load Sample Albums CTA
      expect(find.byKey(const Key('empty_load_samples_btn')), findsOneWidget);

      // Tap real Load Sample Albums button!
      await tester.tap(find.byKey(const Key('empty_load_samples_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // All 4 sample albums visible in A–Z order with "The " ignored (M before Z)
      expect(find.text('Analog Drift'), findsOneWidget);
      expect(find.text('Björkholm Trio'), findsOneWidget);
      expect(find.text('The Midnight Press'), findsOneWidget);
      expect(find.text('Zero Signal'), findsOneWidget);
      expect(find.text('A–Z (IGNORE "THE")'), findsOneWidget);
      expect(find.textContaining("Burned from Maya's Pixel •"), findsOneWidget);

      // Open Settings sheet and toggle "Ignore leading The" OFF live!
      await tester.tap(find.byKey(const Key('shelf_settings_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      await tester.tap(find.byKey(const Key('settings_ignore_the_switch')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      Navigator.of(
        tester.element(find.byKey(const Key('settings_ignore_the_switch'))),
      ).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.text('A–Z (LITERAL)'), findsOneWidget);
      final yBjork = tester.getTopLeft(find.text('Björkholm Trio')).dy;
      final yMidnight = tester.getTopLeft(find.text('The Midnight Press')).dy;
      final yZero = tester.getTopLeft(find.text('Zero Signal')).dy;
      expect(yBjork, lessThan(yMidnight));
      expect(yMidnight, lessThan(yZero));

      // Tap album card -> navigates to AlbumDetailView -> tap track -> MiniPlayerBar appears!
      await tester.tap(find.text('Late Night FM'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.byKey(const Key('album_detail_play_btn')), findsOneWidget);
      expect(find.byKey(const Key('album_detail_burn_copy_btn')), findsNothing);
      await tester.scrollUntilVisible(
        find.byKey(const Key('album_track_0')),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.byKey(const Key('album_track_0')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byKey(const Key('mini_player_bar')), findsOneWidget);
      expect(find.text('Dead Air'), findsWidgets);
    });

    testWidgets('Opening album from Shelf runs expanding Hero cover animation forward and back',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final tmpDir = Directory.systemTemp.createTempSync('burndrop_hero_ui_');
      final storage = LibraryStorage(
        libraryRoot: Directory('${tmpDir.path}/library')
          ..createSync(recursive: true),
        incomingRoot: Directory('${tmpDir.path}/incoming')
          ..createSync(recursive: true),
      );

      final libraryRepo = InMemoryLibraryRepository();
      final settingsRepo = InMemorySettingsRepository();
      final sessionRepo = InMemoryTransferSessionRepository();
      libraryRepo.seedAlbums(buildInMemorySampleAlbums());
      addTearDown(() {
        libraryRepo.dispose();
        settingsRepo.dispose();
        sessionRepo.dispose();
        if (tmpDir.existsSync()) {
          tmpDir.deleteSync(recursive: true);
        }
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            libraryStorageProvider.overrideWithValue(storage),
            libraryRepositoryProvider.overrideWithValue(libraryRepo),
            settingsRepositoryProvider.overrideWithValue(settingsRepo),
            transferSessionRepositoryProvider.overrideWithValue(sessionRepo),
          ],
          child: const BurnDropApp(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Tap album card and sample mid-flight Hero shuttle width
      await tester.tap(find.text('Late Night FM'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));

      final shuttleFinder = find.byKey(const Key('album_cover_hero_shuttle'));
      expect(shuttleFinder, findsOneWidget);
      final midWidth = tester.getSize(shuttleFinder).width;
      expect(midWidth, greaterThan(144.0));
      expect(midWidth, lessThan(412.0));

      // Finish forward animation into Album Detail
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byKey(const Key('album_detail_play_btn')), findsOneWidget);
      expect(shuttleFinder, findsNothing);

      // Pop back and confirm reverse Hero flight runs cleanly
      await tester.pageBack();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(shuttleFinder, findsOneWidget);

      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Late Night FM'), findsOneWidget);
      expect(shuttleFinder, findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
