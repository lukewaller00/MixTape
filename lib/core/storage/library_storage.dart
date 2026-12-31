import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../audio/audio_codec_policy.dart';
import '../models/sort_key_normalizer.dart';
import '../models/staged_album.dart';

/// Thrown when a relative path tries to escape its sandbox root.
class StorageSecurityException implements Exception {
  const StorageSecurityException(this.message);
  final String message;

  @override
  String toString() => 'StorageSecurityException: $message';
}

/// Thrown when a staged track fails size, MIME, or SHA-256 verification.
class StagedIntegrityException implements Exception {
  const StagedIntegrityException(this.message, {this.code = 'HASH_MISMATCH'});
  final String message;
  final String code;

  @override
  String toString() => 'StagedIntegrityException($code): $message';
}

/// Thrown when available free disk space is below `totalBytes * 1.15 + 50 MiB`.
class InsufficientStorageException implements Exception {
  const InsufficientStorageException({
    required this.requiredBytes,
    required this.availableBytes,
  });

  final int requiredBytes;
  final int availableBytes;

  @override
  String toString() =>
      'InsufficientStorageException: need $requiredBytes bytes, only $availableBytes available';
}

/// Returns available free disk bytes for [directory], or `null` if the host OS
/// sandbox does not expose free-space probing.
typedef FreeDiskSpaceChecker = Future<int?> Function(Directory directory);

/// Result of promoting a staged album directory into `library/<albumId>/`.
@immutable
class PreparedLibraryAlbum {
  const PreparedLibraryAlbum({
    required this.albumId,
    required this.coverRelativePath,
    required this.trackRelativePaths,
  });

  final String albumId;

  /// POSIX relative path under `libraryRoot`, or `null` when no cover exists.
  final String? coverRelativePath;

  /// Ordered POSIX relative paths matching `StagedAlbumCommit.tracks`.
  final List<String> trackRelativePaths;
}

/// Result of startup garbage collection across `incoming/` and `library/`.
@immutable
class StorageGcReport {
  const StorageGcReport({
    required this.removedStagingDirs,
    required this.removedTempLibraryDirs,
    required this.removedOrphanAlbumDirs,
  });

  final int removedStagingDirs;
  final int removedTempLibraryDirs;
  final int removedOrphanAlbumDirs;
}

/// Manages BurnDrop's sandboxed `library/` and `incoming/` directories,
/// POSIX-relative path resolution, safe filename sanitization, streaming
/// SHA-256 checks, free-space guards, atomic commits, and startup GC.
class LibraryStorage {
  LibraryStorage({
    required this.libraryRoot,
    required this.incomingRoot,
    FreeDiskSpaceChecker? freeDiskSpaceChecker,
  }) : _freeDiskSpaceChecker = freeDiskSpaceChecker ?? defaultFreeDiskSpaceChecker;

  final Directory libraryRoot;
  final Directory incomingRoot;
  final FreeDiskSpaceChecker _freeDiskSpaceChecker;

  /// Default storage directories:
  /// - `libraryRoot`: `<ApplicationDocumentsDirectory>/library`
  /// - `incomingRoot`: `<ApplicationSupportDirectory>/incoming` (NEVER Cache!)
  static Future<LibraryStorage> openDefault({
    FreeDiskSpaceChecker? freeDiskSpaceChecker,
  }) async {
    final docsDir = await getApplicationDocumentsDirectory();
    final supportDir = await getApplicationSupportDirectory();
    final storage = LibraryStorage(
      libraryRoot: Directory(p.join(docsDir.path, 'library')),
      incomingRoot: Directory(p.join(supportDir.path, 'incoming')),
      freeDiskSpaceChecker: freeDiskSpaceChecker,
    );
    await storage.ensureRootDirectories();
    return storage;
  }

  /// Ensures both `library/` and `incoming/` root directories exist.
  Future<void> ensureRootDirectories() async {
    if (!await libraryRoot.exists()) {
      await libraryRoot.create(recursive: true);
    }
    if (!await incomingRoot.exists()) {
      await incomingRoot.create(recursive: true);
    }
  }

  /// Required free bytes before staging/committing an album:
  /// `ceil(totalBytes * 1.15) + 50 MiB` (`docs/WORK_ORDERS.md` WO-1).
  static int requiredFreeBytes(int totalBytes) {
    final safeTotal = totalBytes < 0 ? 0 : totalBytes;
    return (safeTotal * 1.15).ceil() + 50 * 1024 * 1024;
  }

  /// Verifies sufficient free space on the library volume.
  /// Throws [InsufficientStorageException] when the OS reports fewer free bytes
  /// than [requiredFreeBytes].
  Future<void> assertEnoughDiskSpace(int totalBytes) async {
    await ensureRootDirectories();
    final required = requiredFreeBytes(totalBytes);
    final available = await _freeDiskSpaceChecker(libraryRoot);
    if (available != null && available < required) {
      throw InsufficientStorageException(
        requiredBytes: required,
        availableBytes: available,
      );
    }
  }

  /// Resolves a POSIX-style relative path beneath `libraryRoot`, rejecting any
  /// path-traversal (`..`), absolute path, backslash, or drive-prefix injection.
  File resolveLibraryFile(String relativePosixPath) {
    final fullPath = _resolveWithinRoot(libraryRoot.path, relativePosixPath);
    return File(fullPath);
  }

  /// Resolves a POSIX-style relative path beneath `incomingRoot`.
  File resolveIncomingFile(String relativePosixPath) {
    final fullPath = _resolveWithinRoot(incomingRoot.path, relativePosixPath);
    return File(fullPath);
  }

  /// Resolves an album's directory `<libraryRoot>/<albumId>`.
  Directory resolveAlbumDirectory(String albumId) {
    _validateSingleIdSegment(albumId, label: 'albumId');
    return Directory(p.join(libraryRoot.path, albumId));
  }

  /// Creates `<incomingRoot>/<sessionId>/tracks/` for an incoming transfer or
  /// local import staging job.
  Future<Directory> createStagingDir(String sessionId) async {
    _validateSingleIdSegment(sessionId, label: 'sessionId');
    await ensureRootDirectories();
    final sessionDir = Directory(p.join(incomingRoot.path, sessionId));
    final tracksDir = Directory(p.join(sessionDir.path, 'tracks'));
    await tracksDir.create(recursive: true);
    return sessionDir;
  }

  /// Returns `<incomingRoot>/<sessionId>/tracks/<fileIndex>.part`.
  File stagedTrackPartFile(String sessionId, int fileIndex) {
    _validateSingleIdSegment(sessionId, label: 'sessionId');
    if (fileIndex < 0) {
      throw ArgumentError.value(fileIndex, 'fileIndex', 'must be non-negative');
    }
    return File(
      p.join(incomingRoot.path, sessionId, 'tracks', '$fileIndex.part'),
    );
  }

  /// Returns `<incomingRoot>/<sessionId>/cover.part`.
  File stagedCoverPartFile(String sessionId) {
    _validateSingleIdSegment(sessionId, label: 'sessionId');
    return File(p.join(incomingRoot.path, sessionId, 'cover.part'));
  }

  /// Computes lowercase 64-char hex SHA-256 by streaming [file] from disk.
  static Future<String> computeFileSha256(File file) async {
    final digest = await crypto.sha256.bind(file.openRead()).first;
    return digest.toString();
  }

  /// Computes lowercase 64-char hex SHA-256 of the first [byteCount] bytes of [file].
  static Future<String> computeFilePrefixSha256(File file, int byteCount) async {
    final digest = await crypto.sha256.bind(file.openRead(0, byteCount)).first;
    return digest.toString();
  }

  /// Sanitizes a track title into `<DD>_<TT>_<sanitized_title>.<ext>` using
  /// `[a-z0-9_-]` (max 48 chars for title) and an allowlisted audio extension.
  static String sanitizeTrackFilename({
    required int discNumber,
    required int trackNumber,
    required String title,
    required String mimeType,
    required String originalFilename,
  }) {
    final dd = discNumber.clamp(1, 99).toString().padLeft(2, '0');
    final tt = trackNumber.clamp(1, 999).toString().padLeft(2, '0');
    final folded = foldLatinDiacritics(title.trim()).toLowerCase();
    var slug = folded
        .replaceAll(RegExp(r'[^a-z0-9_-]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    if (slug.length > 48) {
      slug = slug.substring(0, 48).replaceAll(RegExp(r'_+$'), '');
    }
    if (slug.isEmpty) {
      slug = 'track';
    }
    final ext = safeExtensionForAudio(
      mimeType: mimeType,
      originalFilename: originalFilename,
    );
    return '${dd}_${tt}_$slug.$ext';
  }

  /// Validates all staged files (MIME allowlist, cover cap, disk space, and
  /// streaming SHA-256), stages them into `library/<albumId>.tmp/`, and
  /// atomically promotes `library/<albumId>.tmp/` → `library/<albumId>/`.
  Future<PreparedLibraryAlbum> prepareAndPromoteAlbum({
    required StagedAlbumCommit commit,
    required String albumId,
  }) async {
    _validateSingleIdSegment(albumId, label: 'albumId');
    if (commit.tracks.isEmpty) {
      throw const StagedIntegrityException(
        'Cannot commit an album with zero tracks.',
        code: 'EMPTY_ALBUM',
      );
    }

    await ensureRootDirectories();
    await assertEnoughDiskSpace(commit.totalBytes);

    final stagingRoot = Directory(commit.stagingDirPath);
    if (!await stagingRoot.exists()) {
      throw StagedIntegrityException(
        'Staging directory does not exist: ${commit.stagingDirPath}',
        code: 'MISSING_STAGING',
      );
    }

    // 1. Validate MIME types and verify every staged track file BEFORE touching library/.
    final resolvedTrackSources = <File>[];
    for (var i = 0; i < commit.tracks.length; i++) {
      final track = commit.tracks[i];
      if (!isAllowedAudioMimeType(track.mimeType)) {
        throw StagedIntegrityException(
          'Disallowed audio MIME type: ${track.mimeType}',
          code: 'UNSUPPORTED_CODEC',
        );
      }

      final srcPath = _resolveWithinRoot(
        stagingRoot.path,
        track.stagedRelativePath,
      );
      final srcFile = File(srcPath);
      if (!await srcFile.exists()) {
        throw StagedIntegrityException(
          'Missing staged track file at index $i: ${track.stagedRelativePath}',
          code: 'MISSING_FILE',
        );
      }

      final actualSize = await srcFile.length();
      if (actualSize != track.fileSizeBytes) {
        throw StagedIntegrityException(
          'Track $i size mismatch: expected ${track.fileSizeBytes}, got $actualSize',
          code: 'HASH_MISMATCH',
        );
      }

      if (commit.verifyTrackDigests) {
        final actualHash = await computeFileSha256(srcFile);
        if (actualHash.toLowerCase() != track.sha256.toLowerCase()) {
          throw StagedIntegrityException(
            'Track $i SHA-256 mismatch: expected ${track.sha256}, got $actualHash',
            code: 'HASH_MISMATCH',
          );
        }
      }
      resolvedTrackSources.add(srcFile);
    }

    // Validate optional cover file if present.
    File? resolvedCoverSource;
    String? coverExt;
    if (commit.coverStagedRelativePath != null &&
        commit.coverStagedRelativePath!.trim().isNotEmpty) {
      final coverPath = _resolveWithinRoot(
        stagingRoot.path,
        commit.coverStagedRelativePath!,
      );
      final coverFile = File(coverPath);
      if (await coverFile.exists()) {
        final coverLen = await coverFile.length();
        if (coverLen > kMaxCoverArtBytes) {
          throw StagedIntegrityException(
            'Cover art exceeds 5 MiB cap ($coverLen bytes).',
            code: 'COVER_TOO_LARGE',
          );
        }
        if (coverLen > 0) {
          resolvedCoverSource = coverFile;
          coverExt = await _detectSafeCoverExtension(
            coverFile,
            hintExtension: commit.coverExtension,
          );
        }
      }
    }

    // 2. Prepare sibling temp folder `library/<albumId>.tmp/`.
    final tmpDir = Directory(p.join(libraryRoot.path, '$albumId.tmp'));
    final finalDir = Directory(p.join(libraryRoot.path, albumId));
    if (await tmpDir.exists()) {
      await tmpDir.delete(recursive: true);
    }
    if (await finalDir.exists()) {
      throw StateError('Target album directory already exists: ${finalDir.path}');
    }

    final tmpTracksDir = Directory(p.join(tmpDir.path, 'tracks'));
    await tmpTracksDir.create(recursive: true);

    try {
      String? coverRelativePath;
      if (resolvedCoverSource != null && coverExt != null) {
        final coverFilename = 'cover.$coverExt';
        final destCover = File(p.join(tmpDir.path, coverFilename));
        // Non-destructive copy: keep incoming/<session_uuid> intact until DB commit succeeds.
        await _copyFile(resolvedCoverSource, destCover);
        coverRelativePath = p.posix.join(albumId, coverFilename);
      }

      final usedNames = <String>{};
      final trackRelativePaths = <String>[];
      for (var i = 0; i < commit.tracks.length; i++) {
        final track = commit.tracks[i];
        var fileName = sanitizeTrackFilename(
          discNumber: track.discNumber,
          trackNumber: track.trackNumber,
          title: track.title,
          mimeType: track.mimeType,
          originalFilename: track.originalFilename,
        );
        if (!usedNames.add(fileName)) {
          final ext = p.posix.extension(fileName);
          final stem = p.posix.basenameWithoutExtension(fileName);
          var suffix = 2;
          while (!usedNames.add('${stem}_$suffix$ext')) {
            suffix++;
          }
          fileName = '${stem}_$suffix$ext';
        }

        final destFile = File(p.join(tmpTracksDir.path, fileName));
        // Non-destructive copy: preserves staging files for retry if DB transaction rolls back.
        await _copyFile(resolvedTrackSources[i], destFile);
        trackRelativePaths.add(p.posix.join(albumId, 'tracks', fileName));
      }

      // 3. Atomic sibling rename: `<albumId>.tmp` → `<albumId>`.
      await tmpDir.rename(finalDir.path);

      return PreparedLibraryAlbum(
        albumId: albumId,
        coverRelativePath: coverRelativePath,
        trackRelativePaths: trackRelativePaths,
      );
    } catch (_) {
      if (await tmpDir.exists()) {
        try {
          await tmpDir.delete(recursive: true);
        } catch (_) {}
      }
      rethrow;
    }
  }

  /// Rollback helper called if the Drift DB transaction fails after directory
  /// promotion. Ensures zero orphan directories are left in `library/`.
  Future<void> rollbackCommittedAlbum(String albumId) async {
    await deleteAlbumDirectory(albumId);
    final tmpDir = Directory(p.join(libraryRoot.path, '$albumId.tmp'));
    if (await tmpDir.exists()) {
      try {
        await tmpDir.delete(recursive: true);
      } catch (_) {}
    }
  }

  /// Replaces an album's cover image inside `library/<albumId>/`, validating
  /// size <= `kMaxCoverArtBytes` and deleting any stale cover file with a
  /// different extension. Returns the new POSIX-relative cover path.
  Future<String> replaceAlbumCover(String albumId, File sourceImageFile) async {
    _validateSingleIdSegment(albumId, label: 'albumId');
    if (!await sourceImageFile.exists()) {
      throw StagedIntegrityException(
        'Selected cover image does not exist: ${sourceImageFile.path}',
        code: 'MISSING_FILE',
      );
    }
    final length = await sourceImageFile.length();
    if (length <= 0 || length > kMaxCoverArtBytes) {
      throw StagedIntegrityException(
        'Cover art must be between 1 byte and 5 MiB (got $length bytes).',
        code: 'COVER_TOO_LARGE',
      );
    }
    final albumDir = resolveAlbumDirectory(albumId);
    if (!await albumDir.exists()) {
      await albumDir.create(recursive: true);
    }

    final ext = await _detectSafeCoverExtension(
      sourceImageFile,
      hintExtension: p.extension(sourceImageFile.path),
    );
    final newName = 'cover.$ext';
    final destFile = File(p.join(albumDir.path, newName));
    final tmpFile = File(p.join(albumDir.path, 'cover.$ext.tmp'));
    await _copyFile(sourceImageFile, tmpFile);
    if (await destFile.exists()) {
      await destFile.delete();
    }
    await tmpFile.rename(destFile.path);

    await for (final entity in albumDir.list(followLinks: false)) {
      if (entity is File) {
        final base = p.basename(entity.path);
        if (base.startsWith('cover.') && base != newName) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    }

    return p.posix.join(albumId, newName);
  }

  /// Deletes an album's cover file if present inside `library/<albumId>/`.
  Future<void> clearAlbumCover(String albumId, String? existingCoverPath) async {
    _validateSingleIdSegment(albumId, label: 'albumId');
    if (existingCoverPath != null && existingCoverPath.isNotEmpty) {
      final f = resolveLibraryFile(existingCoverPath);
      if (await f.exists()) {
        await f.delete();
      }
    }
    final albumDir = resolveAlbumDirectory(albumId);
    if (await albumDir.exists()) {
      await for (final entity in albumDir.list(followLinks: false)) {
        if (entity is File && p.basename(entity.path).startsWith('cover.')) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    }
  }

  /// Renames a committed track file safely inside `library/<albumId>/tracks/`,
  /// preserving its audio extension, stripping any traversal/directory segments,
  /// avoiding filename collisions, and returning updated relative path, byte
  /// length, and SHA-256 digest.
  Future<({String relativePath, int fileSizeBytes, String sha256})>
      renameTrackFile({
    required String albumId,
    required String currentRelativePath,
    required String requestedFileName,
  }) async {
    _validateSingleIdSegment(albumId, label: 'albumId');
    final currentFile = resolveLibraryFile(currentRelativePath);
    if (!await currentFile.exists()) {
      throw StagedIntegrityException(
        'Track file not found: $currentRelativePath',
        code: 'MISSING_FILE',
      );
    }

    if (requestedFileName.contains('..') ||
        requestedFileName.contains('/') ||
        requestedFileName.contains(r'\') ||
        requestedFileName.contains('\x00') ||
        RegExp(r'^[a-zA-Z]:').hasMatch(requestedFileName)) {
      throw StorageSecurityException(
        'Invalid filename: "$requestedFileName"',
      );
    }

    final originalExt =
        p.extension(currentFile.path).replaceFirst('.', '').toLowerCase();
    final safeExt = originalExt.isEmpty ? 'mp3' : originalExt;

    var rawStem = requestedFileName.trim();
    if (rawStem.toLowerCase().endsWith('.$safeExt')) {
      rawStem = rawStem.substring(0, rawStem.length - safeExt.length - 1);
    } else if (rawStem.contains('.')) {
      final dotIdx = rawStem.lastIndexOf('.');
      final maybeExt = rawStem.substring(dotIdx + 1).toLowerCase();
      if (RegExp(r'^[a-z0-9]{2,5}$').hasMatch(maybeExt)) {
        rawStem = rawStem.substring(0, dotIdx);
      }
    }

    final folded = foldLatinDiacritics(rawStem).toLowerCase();
    var slug = folded
        .replaceAll(RegExp(r'[^a-z0-9_-]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    if (slug.length > 64) {
      slug = slug.substring(0, 64).replaceAll(RegExp(r'_+$'), '');
    }
    if (slug.isEmpty) {
      slug = 'track';
    }

    final tracksDir = Directory(p.join(libraryRoot.path, albumId, 'tracks'));
    if (!await tracksDir.exists()) {
      await tracksDir.create(recursive: true);
    }

    var candidateName = '$slug.$safeExt';
    var targetFile = File(p.join(tracksDir.path, candidateName));
    if (p.normalize(p.absolute(targetFile.path)) !=
        p.normalize(p.absolute(currentFile.path))) {
      var suffix = 2;
      while (await targetFile.exists()) {
        candidateName = '${slug}_$suffix.$safeExt';
        targetFile = File(p.join(tracksDir.path, candidateName));
        suffix++;
      }
      await currentFile.rename(targetFile.path);
    }

    final stats = await measureAndHashFile(targetFile);
    return (
      relativePath: p.posix.join(albumId, 'tracks', candidateName),
      fileSizeBytes: stats.fileSizeBytes,
      sha256: stats.sha256,
    );
  }

  /// Deletes a single file inside [libraryRoot].
  Future<void> deleteLibraryFile(String relativePosixPath) async {
    final f = resolveLibraryFile(relativePosixPath);
    if (await f.exists()) {
      await f.delete();
    }
  }

  /// Resolves `<libraryRoot>/<albumId>/lyrics/<trackId>.lrc`.
  File resolveTrackLyricsFile(String albumId, String trackId) {
    _validateSingleIdSegment(albumId, label: 'albumId');
    _validateSingleIdSegment(trackId, label: 'trackId');
    return File(p.join(libraryRoot.path, albumId, 'lyrics', '$trackId.lrc'));
  }

  /// Best-effort deletion of a track's stored `.lrc` lyrics file.
  Future<void> deleteTrackLyricsFile(String albumId, String trackId) async {
    try {
      final f = resolveTrackLyricsFile(albumId, trackId);
      if (await f.exists()) {
        await f.delete();
      }
    } catch (_) {}
  }

  /// Measures byte size & SHA-256 of a committed file under [libraryRoot].
  Future<({int fileSizeBytes, String sha256})> measureAndHashLibraryFile(
    String relativePosixPath,
  ) async {
    final file = resolveLibraryFile(relativePosixPath);
    return measureAndHashFile(file);
  }

  /// Measures byte size & SHA-256 of [file].
  static Future<({int fileSizeBytes, String sha256})> measureAndHashFile(
    File file,
  ) async {
    final len = await file.length();
    final hash = await computeFileSha256(file);
    return (fileSizeBytes: len, sha256: hash);
  }

  /// Removes `library/<albumId>/` if it exists.
  Future<void> deleteAlbumDirectory(String albumId) async {
    _validateSingleIdSegment(albumId, label: 'albumId');
    final dir = Directory(p.join(libraryRoot.path, albumId));
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }

  /// Safely deletes a staging directory strictly inside [incomingRoot]
  /// (typically after DB commit or cancellation). Throws [StorageSecurityException]
  /// if [stagingDirPath] is not strictly within [incomingRoot].
  Future<void> deleteStagingPath(String stagingDirPath) async {
    final normalizedIncoming = p.normalize(p.absolute(incomingRoot.path));
    final normalizedTarget = p.normalize(p.absolute(stagingDirPath));
    if (!p.isWithin(normalizedIncoming, normalizedTarget)) {
      throw StorageSecurityException(
        'Refused to delete staging path outside incomingRoot: "$stagingDirPath"',
      );
    }
    final dir = Directory(normalizedTarget);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }

  /// Safely deletes `<incomingRoot>/<sessionId>/` if it exists.
  Future<void> deleteIncomingSessionDir(String sessionId) async {
    _validateSingleIdSegment(sessionId, label: 'sessionId');
    final dir = Directory(p.join(incomingRoot.path, sessionId));
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }

  /// Startup garbage collector (`docs/ARCHITECTURE.md` §7 step 5):
  /// - Removes any directory under `incoming/` not listed in [activeSessionIds].
  /// - Removes any `*.tmp` directory under `library/`.
  /// - Removes any orphan album directory under `library/` not in [committedAlbumIds].
  Future<StorageGcReport> runStartupGarbageCollection({
    required Set<String> activeSessionIds,
    required Set<String> committedAlbumIds,
  }) async {
    await ensureRootDirectories();
    var removedStaging = 0;
    var removedTmp = 0;
    var removedOrphans = 0;

    if (await incomingRoot.exists()) {
      await for (final entity in incomingRoot.list(followLinks: false)) {
        final name = p.basename(entity.path);
        if (!activeSessionIds.contains(name)) {
          try {
            await entity.delete(recursive: true);
            removedStaging++;
          } catch (_) {}
        }
      }
    }

    if (await libraryRoot.exists()) {
      await for (final entity in libraryRoot.list(followLinks: false)) {
        final name = p.basename(entity.path);
        if (name.endsWith('.tmp')) {
          try {
            await entity.delete(recursive: true);
            removedTmp++;
          } catch (_) {}
        } else if (entity is Directory && !committedAlbumIds.contains(name)) {
          try {
            await entity.delete(recursive: true);
            removedOrphans++;
          } catch (_) {}
        }
      }
    }

    return StorageGcReport(
      removedStagingDirs: removedStaging,
      removedTempLibraryDirs: removedTmp,
      removedOrphanAlbumDirs: removedOrphans,
    );
  }

  static void _validateSingleIdSegment(String value, {required String label}) {
    if (value.isEmpty ||
        value.contains('/') ||
        value.contains(r'\') ||
        value.contains('..') ||
        value.contains('\x00')) {
      throw StorageSecurityException('Invalid $label: "$value"');
    }
  }

  static String _resolveWithinRoot(String rootPath, String relativePosixPath) {
    if (relativePosixPath.isEmpty ||
        relativePosixPath.contains('\x00') ||
        relativePosixPath.contains(r'\') ||
        relativePosixPath.startsWith('/') ||
        RegExp(r'^[a-zA-Z]:').hasMatch(relativePosixPath)) {
      throw StorageSecurityException(
        'Rejected unsafe relative path: "$relativePosixPath"',
      );
    }

    final segments = relativePosixPath.split('/');
    for (final seg in segments) {
      if (seg.isEmpty || seg == '.' || seg == '..') {
        throw StorageSecurityException(
          'Rejected path traversal segment in "$relativePosixPath"',
        );
      }
    }

    final normalizedRoot = p.normalize(p.absolute(rootPath));
    final candidate = p.normalize(p.joinAll([normalizedRoot, ...segments]));
    if (!p.isWithin(normalizedRoot, candidate)) {
      throw StorageSecurityException(
        'Resolved path "$candidate" escapes root "$normalizedRoot"',
      );
    }
    return candidate;
  }

  static Future<void> _copyFile(File src, File dest) async {
    final sink = dest.openWrite();
    try {
      await sink.addStream(src.openRead());
      await sink.flush();
    } finally {
      await sink.close();
    }
  }

  static Future<String> _detectSafeCoverExtension(
    File file, {
    String? hintExtension,
  }) async {
    try {
      final raf = await file.open();
      try {
        final header = await raf.read(12);
        if (header.length >= 4 &&
            header[0] == 0x89 &&
            header[1] == 0x50 &&
            header[2] == 0x4E &&
            header[3] == 0x47) {
          return 'png';
        }
        if (header.length >= 3 &&
            header[0] == 0xFF &&
            header[1] == 0xD8 &&
            header[2] == 0xFF) {
          return 'jpg';
        }
        if (header.length >= 12 &&
            header[0] == 0x52 &&
            header[1] == 0x49 &&
            header[2] == 0x46 &&
            header[3] == 0x46 &&
            header[8] == 0x57 &&
            header[9] == 0x45 &&
            header[10] == 0x42 &&
            header[11] == 0x50) {
          return 'webp';
        }
      } finally {
        await raf.close();
      }
    } catch (_) {}

    final normalizedHint = hintExtension?.trim().toLowerCase().replaceFirst('.', '');
    if (normalizedHint == 'png' || normalizedHint == 'webp') {
      return normalizedHint!;
    }
    if (normalizedHint == 'jpg' || normalizedHint == 'jpeg') {
      return 'jpg';
    }
    return 'jpg';
  }

  /// Best-effort OS free-space check returning available bytes on the volume
  /// hosting [directory], or `null` when unavailable in the current sandbox.
  static Future<int?> defaultFreeDiskSpaceChecker(Directory directory) async {
    try {
      if (Platform.isAndroid || Platform.isLinux || Platform.isMacOS) {
        final result = await Process.run(
          'df',
          ['-k', directory.path],
        ).timeout(const Duration(seconds: 2));
        if (result.exitCode == 0) {
          final lines = (result.stdout as String)
              .split('\n')
              .map((l) => l.trim())
              .where((l) => l.isNotEmpty)
              .toList();
          if (lines.length >= 2) {
            final cols = lines.last.split(RegExp(r'\s+'));
            if (cols.length >= 4) {
              final availKb = int.tryParse(cols[3]);
              if (availKb != null && availKb >= 0) {
                return availKb * 1024;
              }
            }
          }
        }
      }
    } catch (_) {
      // iOS or restricted sandboxes disallow subprocess calls; fail open rather than blocking transfers.
    }
    return null;
  }
}
