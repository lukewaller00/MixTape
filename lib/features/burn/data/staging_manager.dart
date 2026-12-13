/// Resumable `.part` staging, streaming full-file `0..EOF` SHA-256 verification,
/// free-space enforcement, and atomic commit handoff (`docs/ARCHITECTURE.md` §7
/// & `docs/TRANSFER_PROTOCOL.md` §5).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../../core/models/models.dart';
import '../../../core/storage/library_storage.dart';
import '../domain/burn_ports.dart';
import '../domain/protocol_constants.dart';
import '../domain/transfer_models.dart';

/// Sequential writer for one `<incomingRoot>/<sessionId>/tracks/<index>.part`
/// file supporting exact byte-offset append on resume.
class TrackPartWriter {
  TrackPartWriter._(
    this._raf, {
    required this.file,
    required this.expectedSize,
    required int initialOffset,
  }) : _currentOffset = initialOffset;

  final File file;
  final int expectedSize;
  final RandomAccessFile _raf;
  int _currentOffset;
  bool _closed = false;

  int get currentOffset => _currentOffset;
  bool get isComplete => _currentOffset == expectedSize;

  /// Opens [file] at [startOffset], truncating any stale trailing bytes if
  /// `file.length() > startOffset`.
  static Future<TrackPartWriter> open({
    required File file,
    required int expectedSize,
    required int startOffset,
  }) async {
    if (startOffset < 0 || startOffset > expectedSize) {
      throw RangeError.range(startOffset, 0, expectedSize, 'startOffset');
    }
    await file.parent.create(recursive: true);

    if (startOffset == 0) {
      final raf = await file.open(mode: FileMode.write);
      return TrackPartWriter._(
        raf,
        file: file,
        expectedSize: expectedSize,
        initialOffset: 0,
      );
    }

    if (!await file.exists()) {
      throw FileSystemException(
        'Cannot resume from offset $startOffset: .part file missing',
        file.path,
      );
    }
    final existingLen = await file.length();
    if (existingLen < startOffset) {
      throw FileSystemException(
        'Cannot resume from offset $startOffset: file only has $existingLen bytes',
        file.path,
      );
    }

    // Open in FileMode.append (O_RDWR | O_CREAT, does not truncate). If the
    // file had extra uncommitted bytes beyond startOffset, truncate cleanly.
    final raf = await file.open(mode: FileMode.append);
    if (existingLen > startOffset) {
      await raf.truncate(startOffset);
      await raf.setPosition(startOffset);
    }
    final pos = await raf.position();
    if (pos != startOffset) {
      await raf.setPosition(startOffset);
    }
    return TrackPartWriter._(
      raf,
      file: file,
      expectedSize: expectedSize,
      initialOffset: startOffset,
    );
  }

  /// Appends [chunk] sequentially and advances [currentOffset].
  Future<void> writeChunk(Uint8List chunk) async {
    if (_closed) {
      throw StateError('TrackPartWriter is closed');
    }
    if (_currentOffset + chunk.length > expectedSize) {
      throw RangeError(
        'Chunk overflows expected file size ($expectedSize bytes)',
      );
    }
    if (chunk.isEmpty) return;
    await _raf.writeFrom(chunk);
    _currentOffset += chunk.length;
  }

  Future<void> flush() async {
    if (_closed) return;
    await _raf.flush();
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await _raf.flush();
    } catch (_) {}
    await _raf.close();
  }
}

/// Manages incoming staging directories under `<ApplicationSupport>/incoming/`,
/// exact resume point inspection, streaming `0..EOF` SHA-256 verification, and
/// `StagedAlbumCommit` construction.
class BurnStagingManager {
  const BurnStagingManager({
    required this.storage,
    this.freeSpaceProbe,
  });

  final LibraryStorage storage;
  final FreeSpaceProbe? freeSpaceProbe;

  /// Absolute directory `<incomingRoot>/<sessionId>`.
  Directory sessionDir(String sessionId) {
    final part = storage.stagedCoverPartFile(sessionId);
    return part.parent;
  }

  File _manifestFile(String sessionId) =>
      File(p.join(sessionDir(sessionId).path, 'manifest.json'));

  /// Checks available free disk space for remaining bytes against
  /// `ceil(remainingBytes * 1.15) + 50 MiB`. Throws
  /// [InsufficientStorageException] if insufficient.
  Future<void> assertEnoughFreeSpace({
    required AlbumOfferManifest manifest,
    required ResumePoint resumePoint,
  }) async {
    await storage.ensureRootDirectories();
    final alreadyStaged = manifest.bytesBefore(resumePoint.fileIndex) +
        resumePoint.byteOffset;
    final remaining = (manifest.totalBytes - alreadyStaged).clamp(
      0,
      manifest.totalBytes,
    );
    final requiredBytes = LibraryStorage.requiredFreeBytes(remaining);

    final probe = freeSpaceProbe;
    if (probe != null) {
      final avail = await probe(storage.libraryRoot);
      if (avail != null && avail >= 0 && avail < requiredBytes) {
        throw InsufficientStorageException(
          requiredBytes: requiredBytes,
          availableBytes: avail,
        );
      }
      return;
    }

    await storage.assertEnoughDiskSpace(remaining);
  }

  /// Prepares `<incomingRoot>/<sessionId>/tracks/`, writes `manifest.json`, and
  /// saves optional `cover.part`.
  Future<Directory> prepareSession({
    required String sessionId,
    required AlbumOfferManifest manifest,
    Uint8List? coverBytes,
  }) async {
    final dir = await storage.createStagingDir(sessionId);
    final manifestFile = _manifestFile(sessionId);
    await manifestFile.writeAsString(manifest.toJsonString(), flush: true);

    if (coverBytes != null && coverBytes.isNotEmpty) {
      if (coverBytes.length > BurnProtocol.maxCoverBytes) {
        throw const StagedIntegrityException(
          'Cover art exceeds 5 MiB cap',
          code: 'COVER_TOO_LARGE',
        );
      }
      final coverFile = storage.stagedCoverPartFile(sessionId);
      await coverFile.writeAsBytes(coverBytes, flush: true);
    }
    return dir;
  }

  /// Inspects `<incomingRoot>/<sessionId>/` on disk to determine the exact safe
  /// `(resumeFileIndex, resumeByteOffset)` for [manifest]:
  /// - If a prior staging dir exists for a DIFFERENT `contentFingerprint`, wipes
  ///   it and starts cleanly at `(0, 0)`.
  /// - For each track `0 .. n-1`:
  ///   - Missing `.part` -> `(i, 0)`.
  ///   - `.part` length `> expected.sizeBytes` -> delete corrupt file, `(i, 0)`.
  ///   - `.part` length `== expected.sizeBytes` -> verify full `0..EOF` SHA-256!
  ///     If valid, advance to `i + 1`; if mismatch, delete corrupt file, `(i, 0)`.
  ///   - `0 < length < expected.sizeBytes` -> resume at `(i, length)`.
  /// - If ALL `n` tracks already exist with exact size & valid SHA-256 ->
  ///   returns `ResumePoint(n, 0)` (skip streaming, go straight to commit!).
  Future<ResumePoint> inspectResumePoint({
    required String sessionId,
    required AlbumOfferManifest manifest,
  }) async {
    final dir = sessionDir(sessionId);
    if (!await dir.exists()) {
      return ResumePoint.start;
    }

    // Verify stored manifest matches the incoming content_fingerprint.
    final mFile = _manifestFile(sessionId);
    if (await mFile.exists()) {
      try {
        final raw = jsonDecode(await mFile.readAsString());
        if (raw is Map<String, Object?>) {
          final storedFp =
              (raw['content_fingerprint'] as String?)?.trim().toLowerCase();
          if (storedFp != null && storedFp != manifest.contentFingerprint) {
            await cleanupSession(sessionId);
            return ResumePoint.start;
          }
        }
      } catch (_) {
        await cleanupSession(sessionId);
        return ResumePoint.start;
      }
    }

    for (var i = 0; i < manifest.tracks.length; i++) {
      final track = manifest.tracks[i];
      final partFile = storage.stagedTrackPartFile(sessionId, i);
      if (!await partFile.exists()) {
        return ResumePoint(i, 0);
      }

      final actualLen = await partFile.length();
      if (actualLen > track.sizeBytes) {
        await _tryDelete(partFile);
        return ResumePoint(i, 0);
      }
      if (actualLen == track.sizeBytes) {
        final sha = await LibraryStorage.computeFileSha256(partFile);
        if (sha.toLowerCase() == track.sha256.toLowerCase()) {
          // Track already completely staged & verified!
          continue;
        }
        // Corrupt full-size .part file; reset this track cleanly.
        await _tryDelete(partFile);
        return ResumePoint(i, 0);
      }
      if (actualLen > 0) {
        return ResumePoint(i, actualLen);
      }
      return ResumePoint(i, 0);
    }

    // Every track 0..n-1 is already verified on disk.
    return ResumePoint(manifest.tracks.length, 0);
  }

  /// Opens a sequential [TrackPartWriter] for [track] at [startOffset].
  Future<TrackPartWriter> openTrackWriter({
    required String sessionId,
    required AlbumOfferTrack track,
    required int startOffset,
  }) async {
    await storage.createStagingDir(sessionId);
    final partFile = storage.stagedTrackPartFile(sessionId, track.index);
    return TrackPartWriter.open(
      file: partFile,
      expectedSize: track.sizeBytes,
      startOffset: startOffset,
    );
  }

  /// Computes full-file `0..EOF` streaming SHA-256 on `<sessionId>/tracks/<index>.part`
  /// and checks exact byte length + hash equality against [track].
  Future<bool> verifyTrackFullSha256({
    required String sessionId,
    required AlbumOfferTrack track,
  }) async {
    final partFile = storage.stagedTrackPartFile(sessionId, track.index);
    if (!await partFile.exists()) return false;
    final actualLen = await partFile.length();
    if (actualLen != track.sizeBytes) return false;
    final actualSha = await LibraryStorage.computeFileSha256(partFile);
    return actualSha.toLowerCase() == track.sha256.toLowerCase();
  }

  /// Deletes a corrupt `.part` file after a hash mismatch so a future retry
  /// cannot reuse corrupted bytes.
  Future<void> deleteTrackPart(String sessionId, int fileIndex) async {
    final partFile = storage.stagedTrackPartFile(sessionId, fileIndex);
    await _tryDelete(partFile);
  }

  /// Verifies 100% of tracks (`0..n-1`) in [manifest]. Returns the index of the
  /// first track failing verification, or `null` if all tracks pass.
  Future<int?> verifyAllTracks({
    required String sessionId,
    required AlbumOfferManifest manifest,
  }) async {
    for (final track in manifest.tracks) {
      final ok = await verifyTrackFullSha256(
        sessionId: sessionId,
        track: track,
      );
      if (!ok) return track.index;
    }
    return null;
  }

  /// Builds the [StagedAlbumCommit] handed to [BurnLibraryGateway.commitStagedAlbum]
  /// for atomic directory promote + single Drift transaction.
  Future<StagedAlbumCommit> buildCommit({
    required String sessionId,
    required AlbumOfferManifest manifest,
    required String burnedFromName,
    required DuplicatePolicy duplicatePolicy,
    String? replaceAlbumId,
    DateTime? burnedAt,
  }) async {
    final coverFile = storage.stagedCoverPartFile(sessionId);
    final hasCover = await coverFile.exists() && await coverFile.length() > 0;

    return StagedAlbumCommit(
      stagingDirPath: sessionDir(sessionId).path,
      artistName: manifest.artistName,
      albumTitle: manifest.albumTitle,
      releaseYear: manifest.releaseYear,
      coverStagedRelativePath: hasCover ? 'cover.part' : null,
      coverExtension: manifest.coverExtension,
      burnedFromName: burnedFromName,
      burnedAt: (burnedAt ?? DateTime.now()).toUtc(),
      duplicatePolicy: duplicatePolicy,
      replaceAlbumId: replaceAlbumId,
      transferSessionId: sessionId,
      verifyTrackDigests: true,
      tracks: [
        for (final t in manifest.tracks)
          StagedTrack(
            stagedRelativePath: 'tracks/${t.index}.part',
            originalFilename: t.safeSyntheticFilename,
            title: t.title,
            mimeType: t.mimeType,
            fileSizeBytes: t.sizeBytes,
            sha256: t.sha256,
            discNumber: t.discNumber,
            trackNumber: t.trackNumber,
            durationMs: t.durationMs,
          ),
      ],
    );
  }

  /// Removes `<incomingRoot>/<sessionId>/` cleanly.
  Future<void> cleanupSession(String sessionId) =>
      storage.deleteIncomingSessionDir(sessionId);

  Future<void> _tryDelete(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }
}
