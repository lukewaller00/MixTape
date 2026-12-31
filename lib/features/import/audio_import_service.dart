import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../core/audio/audio_codec_policy.dart';
import '../../core/models/models.dart';
import '../../core/storage/library_storage.dart';

const _uuid = Uuid();

/// Maximum number of tracks allowed per single imported album.
const int kMaxTracksPerAlbum = 500;

/// Maximum uncompressed ZIP extraction budget (2 GiB) to guard against zip bombs.
const int kMaxZipUncompressedBytes = 2 * 1024 * 1024 * 1024;

@immutable
class ImportDuplicatePrompt {
  const ImportDuplicatePrompt({
    required this.artistName,
    required this.albumTitle,
    required this.trackCount,
    required this.totalBytes,
    required this.contentFingerprint,
    required this.existingAlbums,
  });

  final String artistName;
  final String albumTitle;
  final int trackCount;
  final int totalBytes;
  final String contentFingerprint;
  final List<Album> existingAlbums;
}

/// Callback invoked when an imported album matches an existing `content_fingerprint`.
/// Return `DuplicatePolicy.keepBoth`, `DuplicatePolicy.replace`, or `null` to skip/cancel.
typedef ImportDuplicateResolver = Future<DuplicatePolicy?> Function(
  ImportDuplicatePrompt prompt,
);

@immutable
class ImportResult {
  const ImportResult({
    this.importedAlbums = const [],
    this.skippedDuplicates = 0,
    this.skippedUnsupportedFiles = 0,
    this.warnings = const [],
    this.cancelled = false,
  });

  final List<Album> importedAlbums;
  final int skippedDuplicates;
  final int skippedUnsupportedFiles;
  final List<String> warnings;
  final bool cancelled;

  bool get hasImported => importedAlbums.isNotEmpty;
}

@immutable
class ExtractedTrackMeta {
  const ExtractedTrackMeta({
    required this.sourcePath,
    required this.originalFilename,
    required this.artistName,
    required this.albumTitle,
    required this.trackTitle,
    required this.discNumber,
    required this.trackNumber,
    required this.durationMs,
    required this.mimeType,
    required this.fileSizeBytes,
    required this.sha256,
    this.releaseYear,
    this.embeddedCoverBytes,
    this.embeddedCoverExt,
  });

  final String sourcePath;
  final String originalFilename;
  final String artistName;
  final String albumTitle;
  final String trackTitle;
  final int discNumber;
  final int trackNumber;
  final int durationMs;
  final int? releaseYear;
  final String mimeType;
  final int fileSizeBytes;
  final String sha256;
  final Uint8List? embeddedCoverBytes;
  final String? embeddedCoverExt;
}

/// Result returned by Android's native SAF (`ACTION_OPEN_DOCUMENT_TREE`)
/// folder picker after copying supported audio & cover art into staging.
@immutable
class SafPickedDirectory {
  const SafPickedDirectory({
    this.cancelled = false,
    this.folderName,
    this.audioPaths = const [],
    this.skippedUnsupported = 0,
  });

  final bool cancelled;
  final String? folderName;
  final List<String> audioPaths;
  final int skippedUnsupported;
}

/// Injectable SAF directory picker hook (used on Android and in unit tests).
typedef SafDirectoryPicker = Future<SafPickedDirectory?> Function(
  String stagingDirPath,
);

/// Imports DRM-free local audio files, SAF/Files folders, and `.zip` album
/// archives into BurnDrop's sandboxed library (`docs/ARCHITECTURE.md` §4 & §7).
class AudioImportService {
  AudioImportService({
    required this.libraryRepository,
    required this.storage,
    this.safDirectoryPicker,
  });

  static const MethodChannel _mediaImportChannel =
      MethodChannel('com.burndrop.burndrop/media_import');

  final LibraryRepository libraryRepository;
  final LibraryStorage storage;
  final SafDirectoryPicker? safDirectoryPicker;

  /// Opens the platform file picker for one or more DRM-free audio files.
  ///
  /// Uses `FileType.audio` on Android so Scoped Storage providers never hide
  /// `.flac`/`.opus` files; `importFiles(...)` strictly enforces allowlisted
  /// extensions afterwards.
  Future<ImportResult> pickAndImportFiles({
    ImportDuplicateResolver? onDuplicate,
  }) async {
    final picked = Platform.isAndroid
        ? await FilePicker.platform.pickFiles(
            allowMultiple: true,
            type: FileType.audio,
          )
        : await FilePicker.platform.pickFiles(
            allowMultiple: true,
            type: FileType.custom,
            allowedExtensions: kAllowedAudioExtensions.keys.toList(),
          );
    if (picked == null || picked.files.isEmpty) {
      return const ImportResult(cancelled: true);
    }
    final paths = picked.files
        .map((f) => f.path)
        .whereType<String>()
        .where((path) => path.isNotEmpty)
        .toList();
    if (paths.isEmpty) {
      return const ImportResult(cancelled: true);
    }
    return importFiles(paths, onDuplicate: onDuplicate);
  }

  Future<SafPickedDirectory?> _pickDirectoryViaAndroidSaf(
    String stagingDirPath,
  ) async {
    try {
      final raw = await _mediaImportChannel.invokeMapMethod<String, dynamic>(
        'pickDirectorySaf',
        {'stagingDir': stagingDirPath},
      );
      if (raw == null) return const SafPickedDirectory(cancelled: true);
      final cancelled = raw['cancelled'] == true;
      if (cancelled) return const SafPickedDirectory(cancelled: true);
      final audioPaths = (raw['audioPaths'] as List<dynamic>? ?? const [])
          .whereType<String>()
          .toList();
      final skipped = (raw['skippedUnsupported'] as num?)?.toInt() ?? 0;
      final folderName = raw['folderName'] as String?;
      return SafPickedDirectory(
        cancelled: false,
        folderName: folderName,
        audioPaths: audioPaths,
        skippedUnsupported: skipped,
      );
    } on MissingPluginException {
      return null;
    }
  }

  /// Opens the platform folder / Android SAF directory picker and imports all
  /// audio albums inside it.
  Future<ImportResult> pickAndImportDirectory({
    ImportDuplicateResolver? onDuplicate,
  }) async {
    if (safDirectoryPicker != null || Platform.isAndroid) {
      final stagingDir = await storage.createStagingDir('saf-${_uuid.v4()}');
      try {
        final picker = safDirectoryPicker ?? _pickDirectoryViaAndroidSaf;
        final safResult = await picker(stagingDir.path);
        if (safResult != null) {
          if (safResult.cancelled) {
            return const ImportResult(cancelled: true);
          }
          if (safResult.audioPaths.isEmpty) {
            final label = safResult.folderName?.trim().isNotEmpty == true
                ? '"${safResult.folderName!.trim()}"'
                : 'selected folder';
            return ImportResult(
              skippedUnsupportedFiles: safResult.skippedUnsupported,
              warnings: [
                'No supported DRM-free audio files found in $label.',
              ],
            );
          }
          final result = await importFiles(
            safResult.audioPaths,
            fallbackAlbumTitle: safResult.folderName,
            onDuplicate: onDuplicate,
          );
          return ImportResult(
            importedAlbums: result.importedAlbums,
            skippedDuplicates: result.skippedDuplicates,
            skippedUnsupportedFiles:
                result.skippedUnsupportedFiles + safResult.skippedUnsupported,
            warnings: result.warnings,
          );
        }
      } finally {
        try {
          await storage.deleteStagingPath(stagingDir.path);
        } catch (_) {}
      }
    }

    final dirPath = await FilePicker.platform.getDirectoryPath();
    if (dirPath == null || dirPath.isEmpty) {
      return const ImportResult(cancelled: true);
    }
    return importDirectory(dirPath, onDuplicate: onDuplicate);
  }

  /// Opens the platform file picker for a `.zip` album archive and imports it.
  Future<ImportResult> pickAndImportZip({
    ImportDuplicateResolver? onDuplicate,
  }) async {
    final picked = await FilePicker.platform.pickFiles(
      allowMultiple: false,
      type: FileType.custom,
      allowedExtensions: const ['zip'],
    );
    final zipPath = picked?.files.singleOrNull?.path;
    if (zipPath == null || zipPath.isEmpty) {
      return const ImportResult(cancelled: true);
    }
    return importZipFile(zipPath, onDuplicate: onDuplicate);
  }

  /// Imports all supported audio files found recursively under [directoryPath].
  Future<ImportResult> importDirectory(
    String directoryPath, {
    ImportDuplicateResolver? onDuplicate,
  }) async {
    final rootDir = Directory(directoryPath);
    if (!await rootDir.exists()) {
      return ImportResult(
        warnings: ['Selected folder does not exist: $directoryPath'],
      );
    }

    final audioPaths = <String>[];
    var skippedUnsupported = 0;
    await for (final entity in rootDir.list(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      if (name.startsWith('.') || entity.path.contains('__MACOSX')) continue;
      if (isSupportedAudioPath(name)) {
        audioPaths.add(entity.path);
      } else if (!_isKnownCoverFilename(name)) {
        skippedUnsupported++;
      }
    }

    if (audioPaths.isEmpty) {
      return ImportResult(
        skippedUnsupportedFiles: skippedUnsupported,
        warnings: const ['No supported DRM-free audio files found in folder.'],
      );
    }

    final result = await importFiles(
      audioPaths,
      fallbackAlbumTitle: p.basename(rootDir.path),
      onDuplicate: onDuplicate,
    );
    return ImportResult(
      importedAlbums: result.importedAlbums,
      skippedDuplicates: result.skippedDuplicates,
      skippedUnsupportedFiles:
          result.skippedUnsupportedFiles + skippedUnsupported,
      warnings: result.warnings,
    );
  }

  /// Unpacks [zipPath] safely (guarding against Zip Slip and zip bombs) inside
  /// a background isolate and imports all audio albums found inside.
  Future<ImportResult> importZipFile(
    String zipPath, {
    ImportDuplicateResolver? onDuplicate,
  }) async {
    final zipFile = File(zipPath);
    if (!await zipFile.exists()) {
      return ImportResult(warnings: ['ZIP archive not found: $zipPath']);
    }

    final unpackId = 'zip-${_uuid.v4()}';
    final unpackDir = await storage.createStagingDir(unpackId);
    try {
      final extractedFiles = await Isolate.run(
        () => _extractZipSafely(
          zipPath: zipPath,
          destDirPath: unpackDir.path,
        ),
      );
      if (extractedFiles.audioPaths.isEmpty) {
        return ImportResult(
          skippedUnsupportedFiles: extractedFiles.skippedCount,
          warnings: const [
            'No supported DRM-free audio files found in ZIP archive.',
          ],
        );
      }

      final fallbackAlbum = p.basenameWithoutExtension(zipPath);
      final result = await importFiles(
        extractedFiles.audioPaths,
        fallbackAlbumTitle: fallbackAlbum,
        onDuplicate: onDuplicate,
      );
      return ImportResult(
        importedAlbums: result.importedAlbums,
        skippedDuplicates: result.skippedDuplicates,
        skippedUnsupportedFiles:
            result.skippedUnsupportedFiles + extractedFiles.skippedCount,
        warnings: [...extractedFiles.warnings, ...result.warnings],
      );
    } finally {
      try {
        await storage.deleteStagingPath(unpackDir.path);
      } catch (_) {}
    }
  }

  /// Imports a list of local audio file paths, extracting tags on a background
  /// isolate, grouping tracks by album, and atomically committing each album.
  Future<ImportResult> importFiles(
    List<String> filePaths, {
    String? fallbackAlbumTitle,
    ImportDuplicateResolver? onDuplicate,
  }) async {
    final supported = <String>[];
    var skippedUnsupported = 0;
    for (final path in filePaths) {
      if (isSupportedAudioPath(path)) {
        supported.add(path);
      } else {
        skippedUnsupported++;
      }
    }

    if (supported.isEmpty) {
      return ImportResult(
        skippedUnsupportedFiles: skippedUnsupported,
        warnings: const ['No supported audio files selected.'],
      );
    }

    final extracted = await Isolate.run(
      () => _extractMetadataBatch(
        filePaths: supported,
        fallbackAlbumTitle: fallbackAlbumTitle,
      ),
    );

    // Group tracks into albums by canonical artist + normalized album title.
    final grouped = <String, List<ExtractedTrackMeta>>{};
    for (final track in extracted) {
      final key =
          '${computeArtistCanonicalName(track.artistName)}::${track.albumTitle.trim().toLowerCase()}';
      grouped.putIfAbsent(key, () => <ExtractedTrackMeta>[]).add(track);
    }

    final importedAlbums = <Album>[];
    final warnings = <String>[];
    var skippedDuplicates = 0;

    for (final tracks in grouped.values) {
      if (tracks.length > kMaxTracksPerAlbum) {
        warnings.add(
          'Album "${tracks.first.albumTitle}" exceeds $kMaxTracksPerAlbum tracks; truncated to first $kMaxTracksPerAlbum.',
        );
      }
      final boundedTracks = tracks.take(kMaxTracksPerAlbum).toList()
        ..sort((a, b) {
          final byDisc = a.discNumber.compareTo(b.discNumber);
          if (byDisc != 0) return byDisc;
          final byTrack = a.trackNumber.compareTo(b.trackNumber);
          if (byTrack != 0) return byTrack;
          return a.trackTitle.toLowerCase().compareTo(b.trackTitle.toLowerCase());
        });

      if (hasIosUnsupportedCodecs(boundedTracks.map((t) => t.mimeType))) {
        warnings.add(
          'Album "${boundedTracks.first.albumTitle}" contains OGG/Opus tracks, which play on Android but are not natively supported on iOS.',
        );
      }

      final stagingId = 'import-${_uuid.v4()}';
      final stagingDir = await storage.createStagingDir(stagingId);

      try {
        // Stage tracks & cover inside `incoming/<stagingId>/`.
        String? coverRelPath;
        String? coverExt;

        // 1. Prefer embedded cover art from any track in the album.
        for (final t in boundedTracks) {
          if (t.embeddedCoverBytes != null &&
              t.embeddedCoverBytes!.isNotEmpty &&
              t.embeddedCoverBytes!.length <= kMaxCoverArtBytes) {
            final coverFile = File(p.join(stagingDir.path, 'cover.part'));
            await coverFile.writeAsBytes(t.embeddedCoverBytes!, flush: true);
            coverRelPath = 'cover.part';
            coverExt = t.embeddedCoverExt;
            break;
          }
        }

        // 2. Fallback to sibling folder cover art (`cover.jpg`, `folder.png`, etc.).
        if (coverRelPath == null) {
          final folderCover = await _findFolderCover(
            File(boundedTracks.first.sourcePath).parent,
          );
          if (folderCover != null) {
            final len = await folderCover.length();
            if (len > 0 && len <= kMaxCoverArtBytes) {
              final coverDest = File(p.join(stagingDir.path, 'cover.part'));
              await folderCover.copy(coverDest.path);
              coverRelPath = 'cover.part';
              coverExt = p.extension(folderCover.path).replaceFirst('.', '');
            }
          }
        }

        final stagedTracks = <StagedTrack>[];
        for (var i = 0; i < boundedTracks.length; i++) {
          final t = boundedTracks[i];
          final destPart = File(p.join(stagingDir.path, 'tracks', '$i.part'));
          await File(t.sourcePath).copy(destPart.path);
          stagedTracks.add(
            StagedTrack(
              stagedRelativePath: 'tracks/$i.part',
              originalFilename: t.originalFilename,
              title: t.trackTitle,
              mimeType: t.mimeType,
              fileSizeBytes: t.fileSizeBytes,
              sha256: t.sha256,
              discNumber: t.discNumber,
              trackNumber: t.trackNumber,
              durationMs: t.durationMs,
            ),
          );
        }

        final artistName = boundedTracks.first.artistName;
        final albumTitle = boundedTracks.first.albumTitle;
        final releaseYear = boundedTracks
            .map((t) => t.releaseYear)
            .whereType<int>()
            .firstOrNull;

        final baseCommit = StagedAlbumCommit(
          stagingDirPath: stagingDir.path,
          artistName: artistName,
          albumTitle: albumTitle,
          releaseYear: releaseYear,
          coverStagedRelativePath: coverRelPath,
          coverExtension: coverExt,
          tracks: stagedTracks,
          verifyTrackDigests: true,
        );

        // Check duplicate content_fingerprint.
        final existing = await libraryRepository.findByFingerprint(
          baseCommit.contentFingerprint,
        );
        var policy = DuplicatePolicy.keepBoth;
        String? replaceAlbumId;
        if (existing.isNotEmpty) {
          if (onDuplicate != null) {
            final decision = await onDuplicate(
              ImportDuplicatePrompt(
                artistName: artistName,
                albumTitle: albumTitle,
                trackCount: stagedTracks.length,
                totalBytes: baseCommit.totalBytes,
                contentFingerprint: baseCommit.contentFingerprint,
                existingAlbums: existing,
              ),
            );
            if (decision == null) {
              skippedDuplicates++;
              await storage.deleteStagingPath(stagingDir.path);
              continue;
            }
            policy = decision;
            if (policy == DuplicatePolicy.replace) {
              replaceAlbumId = existing.first.id;
            }
          }
        }

        final commit = StagedAlbumCommit(
          stagingDirPath: baseCommit.stagingDirPath,
          artistName: baseCommit.artistName,
          albumTitle: baseCommit.albumTitle,
          releaseYear: baseCommit.releaseYear,
          coverStagedRelativePath: baseCommit.coverStagedRelativePath,
          coverExtension: baseCommit.coverExtension,
          tracks: baseCommit.tracks,
          duplicatePolicy: policy,
          replaceAlbumId: replaceAlbumId,
          verifyTrackDigests: true,
        );

        final album = await libraryRepository.commitStagedAlbum(commit);
        importedAlbums.add(album);
      } catch (e) {
        try {
          await storage.deleteStagingPath(stagingDir.path);
        } catch (_) {}
        warnings.add('Failed to import "${boundedTracks.first.albumTitle}": $e');
      }
    }

    return ImportResult(
      importedAlbums: importedAlbums,
      skippedDuplicates: skippedDuplicates,
      skippedUnsupportedFiles: skippedUnsupported,
      warnings: warnings,
    );
  }
}

class _ZipExtractionResult {
  const _ZipExtractionResult({
    required this.audioPaths,
    required this.skippedCount,
    required this.warnings,
  });

  final List<String> audioPaths;
  final int skippedCount;
  final List<String> warnings;
}

_ZipExtractionResult _extractZipSafely({
  required String zipPath,
  required String destDirPath,
}) {
  final inputStream = InputFileStream(zipPath);
  try {
    final archive = ZipDecoder().decodeStream(inputStream);
    final normalizedRoot = p.normalize(p.absolute(destDirPath));
    final audioPaths = <String>[];
    final warnings = <String>[];
    var skipped = 0;
    var totalExtracted = 0;

    for (final entry in archive.files) {
      if (!entry.isFile) continue;
      final rawName = entry.name.replaceAll(r'\', '/');
      if (rawName.startsWith('/') ||
          rawName.contains('..') ||
          rawName.contains('\x00') ||
          RegExp(r'^[a-zA-Z]:').hasMatch(rawName)) {
        warnings.add('Skipped unsafe ZIP entry path: $rawName');
        skipped++;
        continue;
      }

      final base = p.posix.basename(rawName);
      if (base.isEmpty || base.startsWith('.') || rawName.contains('__MACOSX/')) {
        continue;
      }

      final isAudio = isSupportedAudioPath(base);
      final isCover = _isKnownCoverFilename(base);
      if (!isAudio && !isCover) {
        skipped++;
        continue;
      }

      final expectedSize = entry.size;
      if (isCover && expectedSize > kMaxCoverArtBytes) {
        skipped++;
        continue;
      }
      if (totalExtracted + expectedSize > kMaxZipUncompressedBytes) {
        warnings.add('ZIP archive exceeded maximum 2 GiB safety limit.');
        break;
      }

      final segments = rawName
          .split('/')
          .where((s) => s.isNotEmpty && s != '.')
          .toList();
      final targetPath = p.normalize(p.joinAll([normalizedRoot, ...segments]));
      if (!p.isWithin(normalizedRoot, targetPath)) {
        warnings.add('Blocked Zip Slip path: $rawName');
        skipped++;
        continue;
      }

      final outFile = File(targetPath);
      outFile.parent.createSync(recursive: true);
      final outStream = OutputFileStream(outFile.path);
      try {
        entry.writeContent(outStream);
      } finally {
        outStream.closeSync();
      }
      // Enforce caps against actual extracted byte count (never trust forged ZIP headers).
      final actualLen = outFile.lengthSync();
      if (isCover && actualLen > kMaxCoverArtBytes) {
        try {
          outFile.deleteSync();
        } catch (_) {}
        warnings.add('Skipped oversized cover image in ZIP ($actualLen bytes).');
        skipped++;
        continue;
      }
      if (totalExtracted + actualLen > kMaxZipUncompressedBytes) {
        try {
          outFile.deleteSync();
        } catch (_) {}
        warnings.add('ZIP archive exceeded maximum 2 GiB safety limit.');
        break;
      }
      totalExtracted += actualLen;
      if (isAudio) {
        audioPaths.add(outFile.path);
      }
    }

    return _ZipExtractionResult(
      audioPaths: audioPaths,
      skippedCount: skipped,
      warnings: warnings,
    );
  } finally {
    inputStream.closeSync();
  }
}

Future<List<ExtractedTrackMeta>> _extractMetadataBatch({
  required List<String> filePaths,
  String? fallbackAlbumTitle,
}) async {
  final results = <ExtractedTrackMeta>[];

  for (var i = 0; i < filePaths.length; i++) {
    final filePath = filePaths[i];
    final file = File(filePath);
    if (!await file.exists()) continue;

    final fileName = p.basename(filePath);
    final mime = mimeTypeForAudioPath(fileName);
    if (mime == null) continue;

    final fileSize = await file.length();
    final sha256 = (await crypto.sha256.bind(file.openRead()).first).toString();

    AudioMetadata? tag;
    try {
      tag = readMetadata(file, getImage: true);
    } catch (_) {
      // Sparse or untagged file — fall back cleanly to folder/filename heuristics.
    }

    final heuristics = parseFilenameAndFolderHeuristics(
      filePath,
      fallbackAlbumTitle: fallbackAlbumTitle,
    );

    // Artist precedence (`docs/ARCHITECTURE.md` §4):
    // albumArtist -> artist -> parent folder heuristic -> "Unknown Artist".
    final artistName = _firstNonEmpty([
          tag?.albumArtist,
          tag?.artist,
          heuristics.artistName,
        ]) ??
        kUnknownArtistName;

    final albumTitle = _firstNonEmpty([
          tag?.album,
          heuristics.albumTitle,
          fallbackAlbumTitle,
        ]) ??
        'Untitled Album';

    final trackTitle = _firstNonEmpty([
          tag?.title,
          heuristics.trackTitle,
        ]) ??
        p.basenameWithoutExtension(fileName);

    final discNumber = (tag?.discNumber != null && tag!.discNumber! > 0)
        ? tag.discNumber!
        : (heuristics.discNumber ?? 1);

    final trackNumber = (tag?.trackNumber != null && tag!.trackNumber! > 0)
        ? tag.trackNumber!
        : (heuristics.trackNumber ?? (i + 1));

    var durationMs = tag?.duration?.inMilliseconds ?? 0;
    if (durationMs <= 0 && mime == 'audio/wav') {
      durationMs = _parseWavDurationMs(file) ?? 0;
    }

    int? releaseYear;
    final tagYear = tag?.year?.year;
    if (tagYear != null && tagYear >= 1900 && tagYear <= 2100) {
      releaseYear = tagYear;
    }

    Uint8List? coverBytes;
    String? coverExt;
    if (tag != null) {
      try {
        final pics = tag.pictures;
        if (pics.isNotEmpty) {
          final preferred = pics.firstWhere(
            (pic) => pic.pictureType == PictureType.coverFront,
            orElse: () => pics.first,
          );
          if (preferred.bytes.isNotEmpty &&
              preferred.bytes.length <= kMaxCoverArtBytes) {
            coverBytes = preferred.bytes;
            coverExt = _coverExtFromMime(preferred.mimetype);
          }
        }
      } catch (_) {}
    }

    results.add(
      ExtractedTrackMeta(
        sourcePath: filePath,
        originalFilename: fileName,
        artistName: artistName,
        albumTitle: albumTitle,
        trackTitle: trackTitle,
        discNumber: discNumber,
        trackNumber: trackNumber,
        durationMs: durationMs,
        releaseYear: releaseYear,
        mimeType: mime,
        fileSizeBytes: fileSize,
        sha256: sha256,
        embeddedCoverBytes: coverBytes,
        embeddedCoverExt: coverExt,
      ),
    );
  }

  return results;
}

@immutable
class PathHeuristics {
  const PathHeuristics({
    this.artistName,
    this.albumTitle,
    this.trackTitle,
    this.discNumber,
    this.trackNumber,
  });

  final String? artistName;
  final String? albumTitle;
  final String? trackTitle;
  final int? discNumber;
  final int? trackNumber;
}

/// Parses sparse/tagless track metadata from filename & parent folder structure:
/// - `1-02 Track Title.mp3`, `01 - Track Title.flac`, `03_Track_Title.wav`
/// - Folder `Artist - Album/01 Track.wav`
@visibleForTesting
PathHeuristics parseFilenameAndFolderHeuristics(
  String filePath, {
  String? fallbackAlbumTitle,
}) {
  final stem = p.basenameWithoutExtension(filePath).trim();
  int? discNumber;
  int? trackNumber;
  var trackTitle = stem;

  // Match `DD-TT Title` or `DD_TT_Title`
  final discTrackMatch =
      RegExp(r'^(\d{1,2})[-_](\d{1,3})[\s._-]+(.+)$').firstMatch(stem);
  if (discTrackMatch != null) {
    discNumber = int.tryParse(discTrackMatch.group(1)!);
    trackNumber = int.tryParse(discTrackMatch.group(2)!);
    trackTitle = discTrackMatch.group(3)!;
  } else {
    // Match `01 - Title`, `01. Title`, `01_Title`, `01 Title`
    final trackMatch =
        RegExp(r'^(\d{1,3})[\s._-]+(.+)$').firstMatch(stem);
    if (trackMatch != null) {
      trackNumber = int.tryParse(trackMatch.group(1)!);
      trackTitle = trackMatch.group(2)!;
    }
  }
  trackTitle = trackTitle.replaceAll('_', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

  // Inspect parent directory (`Artist - Album` or `Album`).
  final parentName = p.basename(p.dirname(filePath)).trim();
  String? artistName;
  String? albumTitle;
  if (parentName.isNotEmpty &&
      parentName != '.' &&
      parentName != '/' &&
      !parentName.startsWith('zip-') &&
      !parentName.startsWith('import-')) {
    final split = parentName.split(RegExp(r'\s+[–—-]\s+'));
    if (split.length >= 2) {
      artistName = split.first.trim();
      albumTitle = split.sublist(1).join(' - ').trim();
    } else {
      albumTitle = parentName;
    }
  }
  albumTitle ??= fallbackAlbumTitle;

  return PathHeuristics(
    artistName: _firstNonEmpty([artistName]),
    albumTitle: _firstNonEmpty([albumTitle]),
    trackTitle: _firstNonEmpty([trackTitle]) ?? stem,
    discNumber: discNumber,
    trackNumber: trackNumber,
  );
}

int? _parseWavDurationMs(File file) {
  try {
    final raf = file.openSync();
    try {
      final header = raf.readSync(44);
      if (header.length < 44) return null;
      final bd = ByteData.sublistView(header);
      final isRiff = header[0] == 0x52 &&
          header[1] == 0x49 &&
          header[2] == 0x46 &&
          header[3] == 0x46;
      final isWave = header[8] == 0x57 &&
          header[9] == 0x41 &&
          header[10] == 0x56 &&
          header[11] == 0x45;
      if (!isRiff || !isWave) return null;
      final byteRate = bd.getUint32(28, Endian.little);
      final dataSize = bd.getUint32(40, Endian.little);
      if (byteRate <= 0) return null;
      return ((dataSize / byteRate) * 1000).round();
    } finally {
      raf.closeSync();
    }
  } catch (_) {
    return null;
  }
}

bool _isKnownCoverFilename(String filename) {
  final lower = filename.toLowerCase();
  const stems = {'cover', 'folder', 'front', 'artwork', 'albumart'};
  final ext = p.extension(lower).replaceFirst('.', '');
  if (ext != 'jpg' && ext != 'jpeg' && ext != 'png' && ext != 'webp') {
    return false;
  }
  return stems.contains(p.basenameWithoutExtension(lower));
}

Future<File?> _findFolderCover(Directory dir) async {
  if (!await dir.exists()) return null;
  await for (final entity in dir.list(followLinks: false)) {
    if (entity is File && _isKnownCoverFilename(p.basename(entity.path))) {
      return entity;
    }
  }
  return null;
}

String? _coverExtFromMime(String mime) {
  final lower = mime.toLowerCase();
  if (lower.contains('png')) return 'png';
  if (lower.contains('webp')) return 'webp';
  if (lower.contains('jpeg') || lower.contains('jpg')) return 'jpg';
  return null;
}

String? _firstNonEmpty(Iterable<String?> candidates) {
  for (final c in candidates) {
    if (c != null && c.trim().isNotEmpty) {
      return c.trim();
    }
  }
  return null;
}
