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

  Stream<int> watchAlbumCount();

  Stream<bool> watchHasSampleAlbums();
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
