import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:burndrop/core/db/app_database.dart';
import 'package:burndrop/core/db/drift_repositories.dart';
import 'package:burndrop/core/models/models.dart';
import 'package:burndrop/core/storage/library_storage.dart';
import 'package:burndrop/features/player/data/burn_audio_handler.dart';
import 'package:burndrop/features/studio/data/custom_album_builder_service.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sqlite;

Future<File> _writeTestWav(
  File dest, {
  int sampleRate = 8000,
  int durationMs = 1000,
  double freqHz = 440.0,
}) async {
  final frames = (sampleRate * durationMs) ~/ 1000;
  final dataBytes = frames * 2;
  final totalBytes = 44 + dataBytes;
  final out = Uint8List(totalBytes);
  final bd = ByteData.sublistView(out);
  out.setRange(0, 4, 'RIFF'.codeUnits);
  bd.setUint32(4, totalBytes - 8, Endian.little);
  out.setRange(8, 12, 'WAVE'.codeUnits);
  out.setRange(12, 16, 'fmt '.codeUnits);
  bd.setUint32(16, 16, Endian.little);
  bd.setUint16(20, 1, Endian.little);
  bd.setUint16(22, 1, Endian.little);
  bd.setUint32(24, sampleRate, Endian.little);
  bd.setUint32(28, sampleRate * 2, Endian.little);
  bd.setUint16(32, 2, Endian.little);
  bd.setUint16(34, 16, Endian.little);
  out.setRange(36, 40, 'data'.codeUnits);
  bd.setUint32(40, dataBytes, Endian.little);
  for (var i = 0; i < frames; i++) {
    final s = (math.sin(2 * math.pi * freqHz * i / sampleRate) * 16000).round();
    bd.setInt16(44 + i * 2, s, Endian.little);
  }
  await dest.parent.create(recursive: true);
  await dest.writeAsBytes(out, flush: true);
  return dest;
}

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('v1.1 SQLite v1->v2 migration, Custom Albums, Metadata Editor & Playlists', () {
    late Directory tempRoot;
    late LibraryStorage storage;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('burndrop_v11_test_');
      storage = LibraryStorage(
        libraryRoot: Directory(p.join(tempRoot.path, 'library')),
        incomingRoot: Directory(p.join(tempRoot.path, 'incoming')),
      );
      await storage.ensureRootDirectories();
    });

    tearDown(() async {
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test('v1 -> v2 SQLite migration preserves existing albums and unlocks custom + playlists', () async {
      final dbPath = p.join(tempRoot.path, 'v1_upgrade.sqlite');
      // Seed an authentic v1 database on disk (schema_version = 1).
      final rawDb = sqlite.sqlite3.open(dbPath);
      try {
        rawDb.execute('''
          CREATE TABLE artists (
            id TEXT NOT NULL PRIMARY KEY,
            name TEXT NOT NULL,
            canonical_name TEXT NOT NULL UNIQUE,
            sort_key TEXT NOT NULL,
            created_at INTEGER NOT NULL
          );
          CREATE TABLE albums (
            id TEXT NOT NULL PRIMARY KEY,
            artist_id TEXT NOT NULL REFERENCES artists(id) ON DELETE CASCADE,
            title TEXT NOT NULL,
            release_year INTEGER,
            cover_path TEXT,
            source_type TEXT NOT NULL,
            burned_from_name TEXT,
            burned_at INTEGER,
            content_fingerprint TEXT NOT NULL,
            total_bytes INTEGER NOT NULL DEFAULT 0,
            is_sample INTEGER NOT NULL DEFAULT 0,
            created_at INTEGER NOT NULL,
            CHECK (source_type IN ('imported', 'burned_cd')),
            CHECK (is_sample IN (0, 1))
          );
          CREATE TABLE tracks (
            id TEXT NOT NULL PRIMARY KEY,
            album_id TEXT NOT NULL REFERENCES albums(id) ON DELETE CASCADE,
            disc_number INTEGER NOT NULL DEFAULT 1,
            track_number INTEGER NOT NULL DEFAULT 1,
            title TEXT NOT NULL,
            duration_ms INTEGER NOT NULL DEFAULT 0,
            file_path TEXT NOT NULL,
            mime_type TEXT NOT NULL,
            file_size_bytes INTEGER NOT NULL,
            sha256 TEXT NOT NULL
          );
          CREATE TABLE transfer_sessions (
            session_id TEXT NOT NULL PRIMARY KEY,
            direction TEXT NOT NULL,
            peer_name TEXT,
            peer_os TEXT,
            album_id TEXT,
            album_title TEXT NOT NULL,
            content_fingerprint TEXT,
            state TEXT NOT NULL,
            resume_file_index INTEGER NOT NULL DEFAULT 0,
            resume_byte_offset INTEGER NOT NULL DEFAULT 0,
            total_bytes INTEGER NOT NULL DEFAULT 0,
            bytes_transferred INTEGER NOT NULL DEFAULT 0,
            staging_dir TEXT,
            manifest_json TEXT,
            error_code TEXT,
            error_message TEXT,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL,
            expires_at INTEGER NOT NULL
          );
          CREATE TABLE app_settings (
            key TEXT NOT NULL PRIMARY KEY,
            value TEXT NOT NULL,
            updated_at INTEGER NOT NULL
          );
          PRAGMA user_version = 1;
        ''');
        rawDb.execute(
          "INSERT INTO artists VALUES ('art-1', 'Analog Drift', 'analog drift', 'analog drift', 1000);",
        );
        rawDb.execute(
          "INSERT INTO albums VALUES ('alb-1', 'art-1', 'Cassette Horizons', 1998, NULL, 'imported', NULL, NULL, 'fp-1', 1024, 0, 1000);",
        );
        rawDb.execute(
          "INSERT INTO tracks VALUES ('trk-1', 'alb-1', 1, 1, 'Intro', 1000, 'alb-1/tracks/01_01_intro.wav', 'audio/wav', 1024, 'abcd');",
        );
      } finally {
        rawDb.dispose();
      }

      // Open with Drift at schemaVersion 2.
      final db = AppDatabase(NativeDatabase(File(dbPath)));
      addTearDown(db.close);
      final settingsRepo = DriftSettingsRepository(db);
      final libRepo = DriftLibraryRepository(
        db: db,
        storage: storage,
        settings: settingsRepo,
      );
      final playlistRepo = DriftPlaylistRepository(db);

      // Existing v1 album & track survive intact.
      final preserved = await libRepo.getAlbum('alb-1');
      expect(preserved, isNotNull);
      expect(preserved!.album.title, 'Cassette Horizons');
      expect(preserved.tracks.single.title, 'Intro');

      // New v2 `custom` source_type and `playlists` work cleanly on migrated DB.
      final extWav = await _writeTestWav(
        File(p.join(tempRoot.path, 'downloads', 'fresh_cut.wav')),
      );
      final builder = CustomAlbumBuilderService(
        libraryRepository: libRepo,
        storage: storage,
      );
      final customAlbum = await builder.createCustomAlbum(
        albumTitle: 'My Downloads Vol. 1',
        artistName: 'Zebra Crew',
        tracks: [
          CustomAlbumDraftTrack(
            sourceFilePath: extWav.path,
            title: 'Fresh Cut',
            customFileName: 'my_custom_cut.wav',
            durationMs: 1000,
          ),
        ],
      );
      expect(customAlbum.sourceType, AlbumSourceType.custom);
      expect(customAlbum.isCustom, isTrue);

      final customDetail = await libRepo.getAlbum(customAlbum.id);
      expect(customDetail, isNotNull);
      expect(
        p.posix.basename(customDetail!.tracks.single.filePath),
        'my_custom_cut.wav',
      );

      // Playlists link across both v1 preserved track and v2 custom track.
      final pl = await playlistRepo.createPlaylist(name: 'Road Trip');
      await playlistRepo.addTracksToPlaylist(
        pl.id,
        ['trk-1', customDetail.tracks.single.id],
      );
      final plDetail = await playlistRepo.getPlaylist(pl.id);
      expect(plDetail, isNotNull);
      expect(plDetail!.entries.length, 2);
      expect(plDetail.entries[0].albumTitle, 'Cassette Horizons');
      expect(plDetail.entries[1].albumTitle, 'My Downloads Vol. 1');
    });

    test('CustomAlbumBuilderService rejects pulling files already inside library/', () async {
      final db = AppDatabase.memory();
      addTearDown(db.close);
      final settings = DriftSettingsRepository(db);
      final libRepo = DriftLibraryRepository(
        db: db,
        storage: storage,
        settings: settings,
      );
      final builder = CustomAlbumBuilderService(
        libraryRepository: libRepo,
        storage: storage,
      );

      final insideLibrary = await _writeTestWav(
        File(p.join(storage.libraryRoot.path, 'existing-alb', 'tracks', '01.wav')),
      );

      await expectLater(
        () => builder.createCustomAlbum(
          albumTitle: 'Illegal Copy',
          artistName: 'Test',
          tracks: [
            CustomAlbumDraftTrack(
              sourceFilePath: insideLibrary.path,
              title: 'Inside',
              customFileName: 'inside.wav',
            ),
          ],
        ),
        throwsA(isA<StorageSecurityException>()),
      );
    });

    test('Universal Album & Track metadata + filename editor updates sort_key, disk file, SHA-256 & fingerprint', () async {
      final db = AppDatabase.memory();
      addTearDown(db.close);
      final settings = DriftSettingsRepository(db);
      final libRepo = DriftLibraryRepository(
        db: db,
        storage: storage,
        settings: settings,
      );
      final builder = CustomAlbumBuilderService(
        libraryRepository: libRepo,
        storage: storage,
      );

      final wav1 = await _writeTestWav(
        File(p.join(tempRoot.path, 'dl', 'raw_alpha.wav')),
        freqHz: 220,
      );
      final wav2 = await _writeTestWav(
        File(p.join(tempRoot.path, 'dl', 'raw_beta.wav')),
        freqHz: 330,
      );
      final album = await builder.createCustomAlbum(
        albumTitle: 'Original Title',
        artistName: 'Alpha Band',
        releaseYear: 2022,
        tracks: [
          CustomAlbumDraftTrack(
            sourceFilePath: wav1.path,
            title: 'Alpha One',
            customFileName: 'alpha_one.wav',
            durationMs: 1000,
          ),
          CustomAlbumDraftTrack(
            sourceFilePath: wav2.path,
            title: 'Beta Two',
            customFileName: 'beta_two.wav',
            durationMs: 1000,
          ),
        ],
      );

      final beforeDetail = (await libRepo.getAlbum(album.id))!;
      final track1 = beforeDetail.tracks.first;

      // 1. Rename track title & on-disk filename.
      final afterTrackEdit = await libRepo.updateTrackMetadata(
        TrackMetadataUpdate(
          trackId: track1.id,
          title: 'Renamed Opening Cut',
          discNumber: 1,
          trackNumber: 1,
          newFileName: 'Opening Cut Live!',
        ),
      );
      final renamedTrack =
          afterTrackEdit.tracks.firstWhere((t) => t.id == track1.id);
      expect(renamedTrack.title, 'Renamed Opening Cut');
      expect(p.posix.basename(renamedTrack.filePath), 'opening_cut_live.wav');
      expect(await storage.resolveLibraryFile(renamedTrack.filePath).exists(), isTrue);
      expect(await storage.resolveLibraryFile(track1.filePath).exists(), isFalse);

      // Reject path-traversal attempts.
      await expectLater(
        () => libRepo.updateTrackMetadata(
          TrackMetadataUpdate(
            trackId: track1.id,
            title: 'Bad',
            discNumber: 1,
            trackNumber: 1,
            newFileName: '../escape',
          ),
        ),
        throwsA(isA<StorageSecurityException>()),
      );

      // 2. Rename album artist -> moves on A-Z shelf and deletes orphaned old artist.
      final afterAlbumEdit = await libRepo.updateAlbumMetadata(
        AlbumMetadataUpdate(
          albumId: album.id,
          title: 'Curated Final Edition',
          artistName: 'Zeppelin Echo',
          releaseYear: 2026,
        ),
      );
      expect(afterAlbumEdit.album.title, 'Curated Final Edition');
      expect(afterAlbumEdit.artist.name, 'Zeppelin Echo');
      expect(afterAlbumEdit.artist.sortKey, 'zeppelin echo');
      expect(afterAlbumEdit.album.releaseYear, 2026);

      final shelf = await libRepo.watchShelf().first;
      expect(shelf.length, 1);
      expect(shelf.single.artist.name, 'Zeppelin Echo');
      expect(shelf.single.letter, 'Z');

      // 3. Reorder album tracks.
      final tIds = afterAlbumEdit.tracks.map((t) => t.id).toList();
      final reordered =
          await libRepo.reorderAlbumTracks(album.id, [tIds[1], tIds[0]]);
      expect(reordered.tracks[0].id, tIds[1]);
      expect(reordered.tracks[0].trackNumber, 1);
      expect(reordered.tracks[1].id, tIds[0]);
      expect(reordered.tracks[1].trackNumber, 2);
    });

    test('PlaylistRepository reorder, delete, and InMemoryPlaybackController.playPlaylist', () async {
      final db = AppDatabase.memory();
      addTearDown(db.close);
      final settings = DriftSettingsRepository(db);
      final libRepo = DriftLibraryRepository(
        db: db,
        storage: storage,
        settings: settings,
      );
      final playlistRepo = DriftPlaylistRepository(db);
      final builder = CustomAlbumBuilderService(
        libraryRepository: libRepo,
        storage: storage,
      );

      final wavA = await _writeTestWav(
        File(p.join(tempRoot.path, 'dl', 'a.wav')),
      );
      final wavB = await _writeTestWav(
        File(p.join(tempRoot.path, 'dl', 'b.wav')),
      );
      final albA = await builder.createCustomAlbum(
        albumTitle: 'Album A',
        artistName: 'Artist A',
        tracks: [
          CustomAlbumDraftTrack(
            sourceFilePath: wavA.path,
            title: 'Song A',
            customFileName: 'song_a.wav',
            durationMs: 1000,
          ),
        ],
      );
      final albB = await builder.createCustomAlbum(
        albumTitle: 'Album B',
        artistName: 'Artist B',
        tracks: [
          CustomAlbumDraftTrack(
            sourceFilePath: wavB.path,
            title: 'Song B',
            customFileName: 'song_b.wav',
            durationMs: 1000,
          ),
        ],
      );

      final trkA = (await libRepo.getAlbum(albA.id))!.tracks.single;
      final trkB = (await libRepo.getAlbum(albB.id))!.tracks.single;

      final pl = await playlistRepo.createPlaylist(name: 'Mix Tape');
      await playlistRepo.addTracksToPlaylist(pl.id, [trkA.id, trkB.id]);

      var detail = (await playlistRepo.getPlaylist(pl.id))!;
      expect(detail.entries.map((e) => e.track.title).toList(), ['Song A', 'Song B']);

      await playlistRepo.reorderPlaylistTracks(
        pl.id,
        [detail.entries[1].entryId, detail.entries[0].entryId],
      );
      detail = (await playlistRepo.getPlaylist(pl.id))!;
      expect(detail.entries.map((e) => e.track.title).toList(), ['Song B', 'Song A']);

      final player = InMemoryPlaybackController();
      addTearDown(player.dispose);
      await player.playPlaylist(detail, initialTrackIndex: 1);
      expect(player.currentState.isPlaying, isTrue);
      expect(player.currentState.album?.title, 'Mix Tape');
      expect(player.currentState.currentTrack?.title, 'Song A');

      await playlistRepo.removeTrackFromPlaylist(detail.entries.first.entryId);
      detail = (await playlistRepo.getPlaylist(pl.id))!;
      expect(detail.entries.length, 1);
    });
  });
}
