import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'tables.dart';

part 'app_database.g.dart';

@DriftDatabase(
  tables: [
    Artists,
    Albums,
    Tracks,
    TransferSessions,
    AppSettingsTable,
    Playlists,
    PlaylistTracks,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.e);

  /// Opens the persistent production SQLite database inside the app's
  /// Application Support directory.
  factory AppDatabase.openDefault() {
    return AppDatabase(
      LazyDatabase(() async {
        final supportDir = await getApplicationSupportDirectory();
        final dbFile = File(p.join(supportDir.path, 'burndrop.sqlite'));
        return NativeDatabase.createInBackground(dbFile);
      }),
    );
  }

  /// Opens an in-memory SQLite database for deterministic unit/integration tests.
  factory AppDatabase.memory() {
    return AppDatabase(NativeDatabase.memory());
  }

  @override
  int get schemaVersion => 2;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          await m.createAll();
        },
        onUpgrade: (m, from, to) async {
          if (from < 2) {
            await m.createTable(playlists);
            await m.createTable(playlistTracks);
            await customStatement(
              'CREATE INDEX IF NOT EXISTS idx_playlist_tracks_order ON playlist_tracks (playlist_id, position)',
            );

            // Relax `albums.source_type` CHECK constraint to allow `'custom'` while
            // preserving all v1 rows and foreign-key relationships cleanly.
            await customStatement('PRAGMA foreign_keys = OFF');
            await customStatement('''
              CREATE TABLE albums_v2 (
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
                CHECK (source_type IN ('imported', 'burned_cd', 'custom')),
                CHECK (is_sample IN (0, 1))
              )
            ''');
            await customStatement('''
              INSERT INTO albums_v2 (
                id, artist_id, title, release_year, cover_path, source_type,
                burned_from_name, burned_at, content_fingerprint, total_bytes,
                is_sample, created_at
              )
              SELECT
                id, artist_id, title, release_year, cover_path, source_type,
                burned_from_name, burned_at, content_fingerprint, total_bytes,
                is_sample, created_at
              FROM albums
            ''');
            await customStatement('DROP TABLE albums');
            await customStatement('ALTER TABLE albums_v2 RENAME TO albums');
            await customStatement(
              'CREATE INDEX IF NOT EXISTS idx_albums_artist_order ON albums (artist_id, release_year, title)',
            );
            await customStatement(
              'CREATE INDEX IF NOT EXISTS idx_albums_fingerprint ON albums (content_fingerprint)',
            );
            await customStatement('PRAGMA foreign_keys = ON');
          }
        },
        beforeOpen: (details) async {
          await customStatement('PRAGMA foreign_keys = ON');
          await customStatement('PRAGMA journal_mode = WAL');
        },
      );
}
