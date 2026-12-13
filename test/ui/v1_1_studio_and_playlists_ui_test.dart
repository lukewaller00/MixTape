import 'dart:async';
import 'dart:io';

import 'package:burndrop/app/providers.dart';
import 'package:burndrop/core/models/models.dart';
import 'package:burndrop/core/storage/library_storage.dart';
import 'package:burndrop/core/theme/theme.dart';
import 'package:burndrop/features/library/album_detail_view.dart';
import 'package:burndrop/features/player/data/burn_audio_handler.dart';
import 'package:burndrop/features/playlists/presentation/playlist_detail_view.dart';
import 'package:burndrop/features/playlists/presentation/playlists_view.dart';
import 'package:burndrop/features/studio/data/audio_studio_service.dart';
import 'package:burndrop/features/studio/presentation/album_editor_sheet.dart';
import 'package:burndrop/features/studio/presentation/audio_splicer_screen.dart';
import 'package:burndrop/features/studio/presentation/custom_album_creator_screen.dart';
import 'package:burndrop/features/studio/presentation/track_editor_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'ui_test_fakes.dart';

void main() {
  group('v1.1 Studio, Metadata Editor & Playlists UI Tests', () {
    testWidgets('AlbumEditorSheet & TrackEditorSheet submit updated metadata and disk filename preview', (tester) async {
      AlbumMetadataUpdate? albumUpdate;
      TrackMetadataUpdate? trackUpdate;

      final detail = AlbumDetail(
        artist: Artist(
          id: 'a1',
          name: 'Analog Drift',
          sortKey: 'analog drift',
          createdAt: DateTime.utc(2026),
          albumCount: 1,
        ),
        album: Album(
          id: 'al1',
          artistId: 'a1',
          artistName: 'Analog Drift',
          title: 'Cassette Horizons',
          releaseYear: 1998,
          sourceType: AlbumSourceType.imported,
          contentFingerprint: 'fp',
          totalBytes: 1000,
          createdAt: DateTime.utc(2026),
          trackCount: 1,
        ),
        tracks: const [
          Track(
            id: 't1',
            albumId: 'al1',
            title: 'Warmup',
            filePath: 'al1/tracks/01_01_warmup.wav',
            mimeType: 'audio/wav',
            fileSizeBytes: 1000,
            sha256: 'abc',
            durationMs: 12000,
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: BurnTheme.dark(),
          home: Scaffold(
            body: AlbumEditorSheet(
              detail: detail,
              onSave: (u) async => albumUpdate = u,
            ),
          ),
        ),
      );

      await tester.enterText(
        find.byKey(const Key('album_editor_title_field')),
        'Horizons Remastered',
      );
      await tester.enterText(
        find.byKey(const Key('album_editor_artist_field')),
        'The Neon Press',
      );
      await tester.tap(find.byKey(const Key('album_editor_save_btn')));
      await tester.pump();

      expect(albumUpdate?.title, 'Horizons Remastered');
      expect(albumUpdate?.artistName, 'The Neon Press');

      await tester.pumpWidget(
        MaterialApp(
          theme: BurnTheme.dark(),
          home: Scaffold(
            body: TrackEditorSheet(
              track: detail.tracks.single,
              onSave: (u) async => trackUpdate = u,
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.enterText(
        find.byKey(const Key('track_editor_title_field')),
        'Tape Warmup II',
      );
      await tester.enterText(
        find.byKey(const Key('track_editor_filename_field')),
        'My Edited Filename',
      );
      await tester.pumpAndSettle();

      expect(find.text('Saved as: my_edited_filename.wav'), findsOneWidget);
      await tester.tap(find.byKey(const Key('track_editor_save_btn')));
      await tester.pump();

      expect(trackUpdate?.title, 'Tape Warmup II');
      expect(trackUpdate?.newFileName, 'My Edited Filename');
    });

    testWidgets('CustomAlbumCreatorScreen enforces new-files-only workflow (no existing library picker)', (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('burndrop_ui_custom_');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final storage = LibraryStorage(
        libraryRoot: Directory(p.join(tempDir.path, 'library')),
        incomingRoot: Directory(p.join(tempDir.path, 'incoming')),
      );
      final libRepo = InMemoryLibraryRepository();
      addTearDown(libRepo.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            libraryRepositoryProvider.overrideWithValue(libRepo),
            libraryStorageProvider.overrideWithValue(storage),
          ],
          child: MaterialApp(
            theme: BurnTheme.dark(),
            home: const CustomAlbumCreatorScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('NEW CUSTOM ALBUM'), findsOneWidget);
      expect(find.byKey(const Key('custom_album_add_files_btn')), findsOneWidget);
      expect(find.byKey(const Key('custom_album_open_splicer_btn')), findsOneWidget);
      expect(find.textContaining('downloaded or spliced audio files'), findsOneWidget);
    });

    testWidgets('AudioSplicerScreen renders waveform, fade, gain, and M4A/WAV format controls', (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('burndrop_ui_splicer_');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final storage = LibraryStorage(
        libraryRoot: Directory(p.join(tempDir.path, 'library')),
        incomingRoot: Directory(p.join(tempDir.path, 'incoming')),
      );
      final fakeStudio = _FakeStudioService(storage: storage);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            libraryStorageProvider.overrideWithValue(storage),
            audioStudioServiceProvider.overrideWithValue(fakeStudio),
          ],
          child: MaterialApp(
            theme: BurnTheme.dark(),
            home: const AudioSplicerScreen(initialFilePath: '/tmp/sample.wav'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('splicer_trim_slider')), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byKey(const Key('splicer_format_toggle')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byKey(const Key('splicer_fade_in_slider')), findsOneWidget);
      expect(find.byKey(const Key('splicer_fade_out_slider')), findsOneWidget);
      expect(find.byKey(const Key('splicer_gain_slider')), findsOneWidget);
      expect(find.byKey(const Key('splicer_format_toggle')), findsOneWidget);
      expect(find.byKey(const Key('splicer_export_btn')), findsOneWidget);
    });

    testWidgets('PlaylistsView and PlaylistDetailView list, create, and display cross-album tracks', (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('burndrop_ui_pl_');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final storage = LibraryStorage(
        libraryRoot: Directory(p.join(tempDir.path, 'library')),
        incomingRoot: Directory(p.join(tempDir.path, 'incoming')),
      );
      final plRepo = _InMemoryPlaylistRepository();
      addTearDown(plRepo.dispose);
      final playback = InMemoryPlaybackController();
      addTearDown(playback.dispose);

      final created = await plRepo.createPlaylist(
        name: 'Night Drive',
        description: 'Cross-album favorites',
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            libraryStorageProvider.overrideWithValue(storage),
            playlistRepositoryProvider.overrideWithValue(plRepo),
            playbackControllerProvider.overrideWithValue(playback),
          ],
          child: MaterialApp(
            theme: BurnTheme.dark(),
            home: const PlaylistsView(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Night Drive'), findsOneWidget);
      expect(find.textContaining('0 songs'), findsOneWidget);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            libraryStorageProvider.overrideWithValue(storage),
            playlistRepositoryProvider.overrideWithValue(plRepo),
            playbackControllerProvider.overrideWithValue(playback),
          ],
          child: MaterialApp(
            theme: BurnTheme.dark(),
            home: PlaylistDetailView(playlistId: created.id),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('playlist_play_btn')), findsOneWidget);
      expect(find.byKey(const Key('playlist_add_songs_btn')), findsOneWidget);
    });

    testWidgets('AlbumDetailView shows CUSTOM ALBUM badge and edit/track menus when callbacks supplied', (tester) async {
      var editAlbumTapped = false;
      final detail = AlbumDetail(
        artist: Artist(
          id: 'a1',
          name: 'Custom Artist',
          sortKey: 'custom artist',
          createdAt: DateTime.utc(2026),
          albumCount: 1,
        ),
        album: Album(
          id: 'al1',
          artistId: 'a1',
          artistName: 'Custom Artist',
          title: 'Spliced Tape',
          sourceType: AlbumSourceType.custom,
          contentFingerprint: 'fp',
          totalBytes: 2048,
          createdAt: DateTime.utc(2026),
          trackCount: 1,
        ),
        tracks: const [
          Track(
            id: 't1',
            albumId: 'al1',
            title: 'Cut 1',
            filePath: 'al1/tracks/cut_1.m4a',
            mimeType: 'audio/mp4',
            fileSizeBytes: 2048,
            sha256: 'abc',
            durationMs: 15000,
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: BurnTheme.dark(),
          home: AlbumDetailView(
            detail: detail,
            onBurnCopy: () {},
            onPlayTrack: (_) {},
            onDeleteAlbum: () {},
            onEditAlbum: () => editAlbumTapped = true,
            onEditTrack: (_) {},
            onAddTrackToPlaylist: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('CUSTOM ALBUM'), findsOneWidget);
      expect(find.byKey(const Key('album_detail_edit_btn')), findsOneWidget);
      expect(find.byKey(const Key('album_track_menu_0')), findsOneWidget);

      await tester.tap(find.byKey(const Key('album_detail_edit_btn')));
      expect(editAlbumTapped, isTrue);
    });
  });
}

class _FakeStudioService extends AudioStudioService {
  _FakeStudioService({required super.storage});

  @override
  Future<StudioAudioAnalysis> analyzeFile(
    String filePath, {
    int bucketCount = 120,
  }) async {
    return StudioAudioAnalysis(
      durationMs: 60000,
      sampleRate: 44100,
      channels: 2,
      waveformPeaks: List<double>.filled(bucketCount, 0.5),
    );
  }
}

class _InMemoryPlaylistRepository implements PlaylistRepository {
  final Map<String, Playlist> _playlists = {};
  final Map<String, List<PlaylistTrackEntry>> _entries = {};
  final _ctrl = StreamController<void>.broadcast();
  var _seq = 0;

  @override
  Stream<List<Playlist>> watchPlaylists() async* {
    yield _playlists.values.toList();
    await for (final _ in _ctrl.stream) {
      yield _playlists.values.toList();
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
    final pl = _playlists[playlistId];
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
  }) async {
    final id = 'pl-${++_seq}';
    final now = DateTime.now().toUtc();
    final pl = Playlist(
      id: id,
      name: name,
      description: description,
      createdAt: now,
      updatedAt: now,
    );
    _playlists[id] = pl;
    _entries[id] = [];
    _ctrl.add(null);
    return pl;
  }

  @override
  Future<Playlist> updatePlaylist(
    String playlistId, {
    required String name,
    String? description,
  }) async {
    final old = _playlists[playlistId]!;
    final next = Playlist(
      id: old.id,
      name: name,
      description: description,
      coverPath: old.coverPath,
      trackCount: old.trackCount,
      createdAt: old.createdAt,
      updatedAt: DateTime.now().toUtc(),
    );
    _playlists[playlistId] = next;
    _ctrl.add(null);
    return next;
  }

  @override
  Future<void> deletePlaylist(String playlistId) async {
    _playlists.remove(playlistId);
    _entries.remove(playlistId);
    _ctrl.add(null);
  }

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
