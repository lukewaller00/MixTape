import 'package:meta/meta.dart';

import 'content_fingerprint.dart';

/// Duplicate resolution policy when an album's `content_fingerprint` already
/// exists in the library (`docs/ARCHITECTURE.md` §6).
enum DuplicatePolicy {
  keepBoth('keep_both'),
  replace('replace');

  const DuplicatePolicy(this.wireValue);
  final String wireValue;

  static DuplicatePolicy fromWire(String v) => DuplicatePolicy.values
      .firstWhere((e) => e.wireValue == v, orElse: () => DuplicatePolicy.keepBoth);
}

/// One staged, SHA-256-verified audio track inside a staging session directory.
@immutable
class StagedTrack {
  const StagedTrack({
    required this.stagedRelativePath,
    required this.originalFilename,
    required this.title,
    required this.mimeType,
    required this.fileSizeBytes,
    required this.sha256,
    this.discNumber = 1,
    this.trackNumber = 1,
    this.durationMs = 0,
  });

  /// Relative path inside [StagedAlbumCommit.stagingDirPath], e.g. `tracks/0.part`.
  final String stagedRelativePath;

  /// Original filename (used only to extract allowlisted extension; never trusted as a path).
  final String originalFilename;
  final String title;
  final String mimeType;
  final int fileSizeBytes;

  /// Expected 64-character lowercase hex SHA-256 digest.
  final String sha256;
  final int discNumber;
  final int trackNumber;
  final int durationMs;
}

/// A fully staged album (from local import, sample generator, or incoming burn)
/// ready for atomic staging-to-library commit (`docs/ARCHITECTURE.md` §7).
@immutable
class StagedAlbumCommit {
  const StagedAlbumCommit({
    required this.stagingDirPath,
    required this.artistName,
    required this.albumTitle,
    required this.tracks,
    this.releaseYear,
    this.coverStagedRelativePath,
    this.coverExtension,
    this.burnedFromName,
    this.burnedAt,
    this.isSample = false,
    this.isCustom = false,
    this.duplicatePolicy = DuplicatePolicy.keepBoth,
    this.replaceAlbumId,
    this.transferSessionId,
    this.verifyTrackDigests = true,
  });

  /// Absolute directory containing staged cover and track files.
  /// Consumed and deleted on successful commit.
  final String stagingDirPath;
  final String artistName;
  final String albumTitle;
  final int? releaseYear;

  /// Relative path inside [stagingDirPath] to the staged cover image (e.g. `cover.part` or `cover.png`).
  final String? coverStagedRelativePath;

  /// Explicit cover extension (`png`, `jpg`, `jpeg`, `webp`); inferred from magic bytes/path if null.
  final String? coverExtension;

  /// Non-null ⇒ committed with `source_type = 'burned_cd'`.
  final String? burnedFromName;
  final DateTime? burnedAt;
  final bool isSample;
  final bool isCustom;
  final List<StagedTrack> tracks;
  final DuplicatePolicy duplicatePolicy;

  /// When [duplicatePolicy] is [DuplicatePolicy.replace], the album id to atomically replace.
  /// If null while [duplicatePolicy] is [DuplicatePolicy.replace], replaces the first
  /// existing album matching [contentFingerprint].
  final String? replaceAlbumId;

  /// Optional `transfer_sessions.session_id` to mark `'completed'` inside the same DB transaction.
  final String? transferSessionId;

  /// When true (default), re-verifies every staged file's byte length & SHA-256
  /// before touching `library/` or SQLite.
  final bool verifyTrackDigests;

  bool get isBurnedCd => burnedFromName != null;

  int get totalBytes => tracks.fold(0, (sum, t) => sum + t.fileSizeBytes);

  String get contentFingerprint => computeContentFingerprint(
        tracks.map((t) => (sha256: t.sha256, fileSizeBytes: t.fileSizeBytes)),
      );
}
