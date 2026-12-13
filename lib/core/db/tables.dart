import 'package:drift/drift.dart';

/// `artists` table (`docs/ARCHITECTURE.md` §4).
@DataClassName('ArtistRow')
@TableIndex(name: 'idx_artists_sort_key', columns: {#sortKey, #name, #id})
class Artists extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get canonicalName => text().unique()();
  TextColumn get sortKey => text()();
  IntColumn get createdAt => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

/// `albums` table (`docs/ARCHITECTURE.md` §4).
@DataClassName('AlbumRow')
@TableIndex(
  name: 'idx_albums_artist_order',
  columns: {#artistId, #releaseYear, #title},
)
@TableIndex(name: 'idx_albums_fingerprint', columns: {#contentFingerprint})
class Albums extends Table {
  TextColumn get id => text()();
  TextColumn get artistId =>
      text().references(Artists, #id, onDelete: KeyAction.cascade)();
  TextColumn get title => text()();
  IntColumn get releaseYear => integer().nullable()();

  /// POSIX-style relative path under `libraryRoot` (e.g. `<album_uuid>/cover.png`).
  TextColumn get coverPath => text().nullable()();
  TextColumn get sourceType => text()();
  TextColumn get burnedFromName => text().nullable()();
  IntColumn get burnedAt => integer().nullable()();
  TextColumn get contentFingerprint => text()();
  IntColumn get totalBytes => integer().withDefault(const Constant(0))();
  BoolColumn get isSample => boolean().withDefault(const Constant(false))();
  IntColumn get createdAt => integer()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<String> get customConstraints => const [
        "CHECK (source_type IN ('imported', 'burned_cd', 'custom'))",
        'CHECK (is_sample IN (0, 1))',
      ];
}

/// `tracks` table (`docs/ARCHITECTURE.md` §4).
@DataClassName('TrackRow')
@TableIndex(
  name: 'idx_tracks_album_order',
  columns: {#albumId, #discNumber, #trackNumber},
)
class Tracks extends Table {
  TextColumn get id => text()();
  TextColumn get albumId =>
      text().references(Albums, #id, onDelete: KeyAction.cascade)();
  IntColumn get discNumber => integer().withDefault(const Constant(1))();
  IntColumn get trackNumber => integer().withDefault(const Constant(1))();
  TextColumn get title => text()();
  IntColumn get durationMs => integer().withDefault(const Constant(0))();

  /// POSIX-style relative path under `libraryRoot`.
  TextColumn get filePath => text()();
  TextColumn get mimeType => text()();
  IntColumn get fileSizeBytes => integer()();
  TextColumn get sha256 => text()();

  @override
  Set<Column> get primaryKey => {id};
}

/// `transfer_sessions` table (`docs/ARCHITECTURE.md` §4).
@DataClassName('TransferSessionRow')
@TableIndex(
  name: 'idx_transfer_sessions_state_updated',
  columns: {#state, #updatedAt},
)
class TransferSessions extends Table {
  TextColumn get sessionId => text()();
  TextColumn get direction => text()();
  TextColumn get peerName => text().nullable()();
  TextColumn get peerOs => text().nullable()();
  TextColumn get albumId =>
      text().nullable().references(Albums, #id, onDelete: KeyAction.setNull)();
  TextColumn get albumTitle => text()();
  TextColumn get contentFingerprint => text().nullable()();
  TextColumn get state => text()();
  IntColumn get resumeFileIndex => integer().withDefault(const Constant(0))();
  IntColumn get resumeByteOffset => integer().withDefault(const Constant(0))();
  IntColumn get totalBytes => integer().withDefault(const Constant(0))();
  IntColumn get bytesTransferred => integer().withDefault(const Constant(0))();

  /// Relative session folder name under `incomingRoot`.
  TextColumn get stagingDir => text().nullable()();
  TextColumn get manifestJson => text().nullable()();
  TextColumn get errorCode => text().nullable()();
  TextColumn get errorMessage => text().nullable()();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();
  IntColumn get expiresAt => integer()();

  @override
  Set<Column> get primaryKey => {sessionId};

  @override
  List<String> get customConstraints => const [
        "CHECK (direction IN ('send', 'receive'))",
        "CHECK (peer_os IS NULL OR peer_os IN ('ios', 'android', 'unknown'))",
        "CHECK (state IN ('idle', 'readyToBurn', 'readyToReceive', 'proximityLockOn', 'bleHandshake', 'transportNegotiation', 'dataPlaneConnecting', 'burning', 'verifying', 'pausedResumable', 'completed', 'failed', 'cancelled'))",
      ];
}

/// `app_settings` key-value table (`docs/ARCHITECTURE.md` §4).
@DataClassName('AppSettingRow')
class AppSettingsTable extends Table {
  @override
  String get tableName => 'app_settings';

  TextColumn get key => text()();
  TextColumn get value => text()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column> get primaryKey => {key};
}

/// `playlists` table for cross-album song collections (v1.1).
@DataClassName('PlaylistRow')
class Playlists extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get description => text().nullable()();
  TextColumn get coverPath => text().nullable()();
  IntColumn get createdAt => integer()();
  IntColumn get updatedAt => integer()();

  @override
  Set<Column> get primaryKey => {id};
}

/// `playlist_tracks` ordered join table linking playlists to existing library tracks (v1.1).
@DataClassName('PlaylistTrackRow')
@TableIndex(
  name: 'idx_playlist_tracks_order',
  columns: {#playlistId, #position},
)
class PlaylistTracks extends Table {
  TextColumn get id => text()();
  TextColumn get playlistId =>
      text().references(Playlists, #id, onDelete: KeyAction.cascade)();
  TextColumn get trackId =>
      text().references(Tracks, #id, onDelete: KeyAction.cascade)();
  IntColumn get position => integer()();
  IntColumn get addedAt => integer()();

  @override
  Set<Column> get primaryKey => {id};
}
