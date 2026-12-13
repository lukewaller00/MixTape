import 'library_models.dart';
import 'staged_album.dart';
import 'transfer_session.dart';

/// Read/write access to the local A–Z album library (Drift-backed).
abstract interface class LibraryRepository {
  /// Reactive A–Z shelf: artists ordered `A`–`Z` then `#`, albums within each
  /// artist by `COALESCE(release_year, 9999) ASC, LOWER(title) ASC, created_at ASC`.
  /// Artists with zero albums are omitted.
  Stream<List<ArtistShelfSection>> watchShelf();

  /// Reactive album detail (emits `null` if not found or deleted).
  Stream<AlbumDetail?> watchAlbum(String albumId);

  Future<AlbumDetail?> getAlbum(String albumId);

  /// Finds albums matching an exact canonical [fingerprint].
  Future<List<Album>> findByFingerprint(String fingerprint);

  /// Fast metadata pre-check before streaming (normalized artist + album title +
  /// track count + total bytes).
  Future<List<Album>> findLikelyDuplicates({
    required String artistName,
    required String albumTitle,
    required int trackCount,
    required int totalBytes,
  });

  /// Atomically verifies staged files, prepares `library/<album_uuid>/`,
  /// commits artist/album/tracks in a single Drift transaction (optionally
  /// replacing an existing duplicate and/or marking `transferSessionId` completed),
  /// and cleans up staging.
  Future<Album> commitStagedAlbum(StagedAlbumCommit commit);

  /// Deletes an album from SQLite (plus orphaned artist if last album) and
  /// removes its sandbox directory.
  Future<void> deleteAlbum(String albumId);

  /// Deletes all sample albums (`is_sample == true`) and their sandbox files.
  /// Returns the number of sample albums removed.
  Future<int> deleteSampleAlbums();

  /// Rebuilds every artist's `sort_key` inside a single transaction.
  Future<void> rebuildSortKeys({required bool ignoreLeadingThe});

  /// Updates an existing album's title, artist (`sort_key` recomputed), year,
  /// or cover art, syncing embedded audio tags best-effort and recomputing
  /// `burndrop-fp-v1`. Works for imported, burned CD-R, and custom albums.
  Future<AlbumDetail> updateAlbumMetadata(AlbumMetadataUpdate update);

  /// Updates a track's title, disc/track numbers, and optionally renames its
  /// sanitized file on disk, syncing embedded tags and recomputing SHA-256 and
  /// album `burndrop-fp-v1`.
  Future<AlbumDetail> updateTrackMetadata(TrackMetadataUpdate update);

  /// Reorders tracks inside an album (`track_number = 1..N`) and updates
  /// `content_fingerprint`.
  Future<AlbumDetail> reorderAlbumTracks(
    String albumId,
    List<String> orderedTrackIds,
  );

  /// Deletes a single track (or the whole album if it was the last track).
  Future<void> deleteTrack(String trackId);

  /// Lists all albums with their ordered tracks (A–Z by artist) for cross-album
  /// playlist curation.
  Future<List<AlbumDetail>> listAllAlbumDetails();

  Stream<int> watchAlbumCount();

  Stream<bool> watchHasSampleAlbums();
}

/// Read/write access to cross-album [Playlist]s (`playlists` + `playlist_tracks`).
abstract interface class PlaylistRepository {
  Stream<List<Playlist>> watchPlaylists();

  Stream<PlaylistDetail?> watchPlaylist(String playlistId);

  Future<PlaylistDetail?> getPlaylist(String playlistId);

  Future<Playlist> createPlaylist({
    required String name,
    String? description,
  });

  Future<Playlist> updatePlaylist(
    String playlistId, {
    required String name,
    String? description,
  });

  Future<void> deletePlaylist(String playlistId);

  Future<void> addTracksToPlaylist(
    String playlistId,
    List<String> trackIds,
  );

  Future<void> removeTrackFromPlaylist(String entryId);

  Future<void> reorderPlaylistTracks(
    String playlistId,
    List<String> orderedEntryIds,
  );
}

/// Persistence for resumable transfer sessions (`transfer_sessions`).
abstract interface class TransferSessionRepository {
  Future<void> upsert(TransferSessionRecord record);

  Future<TransferSessionRecord?> get(String sessionId);

  /// Checkpoints flushed `.part` progress to SQLite.
  Future<void> updateProgress(
    String sessionId, {
    required int resumeFileIndex,
    required int resumeByteOffset,
    required int bytesTransferred,
    String? state,
  });

  Future<void> updateState(
    String sessionId,
    String state, {
    String? albumId,
    String? errorCode,
    String? errorMessage,
  });

  /// Active/paused sessions eligible for resume (not yet expired).
  Future<List<TransferSessionRecord>> listResumable({DateTime? now});

  Stream<List<TransferSessionRecord>> watchAll();

  Future<void> delete(String sessionId);

  /// Deletes sessions past `expires_at` (or terminal sessions with leftover staging)
  /// and returns their session IDs so staging directories can be garbage-collected.
  Future<List<String>> purgeExpired({DateTime? now});
}

/// Persistence for local BurnDrop settings (`app_settings`).
abstract interface class SettingsRepository {
  Future<AppSettings> load();

  Stream<AppSettings> watch();

  Future<void> setIgnoreLeadingThe(bool value);

  Future<void> setDeviceDisplayName(String displayName);

  Future<void> setBurnSfxEnabled(bool value);
}
