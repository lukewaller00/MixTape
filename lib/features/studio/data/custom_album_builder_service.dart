import 'dart:io';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../../core/audio/audio_codec_policy.dart';
import '../../../core/models/models.dart';
import '../../../core/storage/library_storage.dart';

const _uuid = Uuid();

/// Draft track belonging exclusively to a newly created Custom Album.
/// Always backed by an external downloaded/imported/spliced file path on disk —
/// never by an existing album track in the library.
@immutable
class CustomAlbumDraftTrack {
  const CustomAlbumDraftTrack({
    required this.sourceFilePath,
    required this.title,
    required this.customFileName,
    this.durationMs = 0,
    this.mimeType,
  });

  final String sourceFilePath;
  final String title;
  final String customFileName;
  final int durationMs;
  final String? mimeType;

  CustomAlbumDraftTrack copyWith({
    String? sourceFilePath,
    String? title,
    String? customFileName,
    int? durationMs,
    String? mimeType,
  }) =>
      CustomAlbumDraftTrack(
        sourceFilePath: sourceFilePath ?? this.sourceFilePath,
        title: title ?? this.title,
        customFileName: customFileName ?? this.customFileName,
        durationMs: durationMs ?? this.durationMs,
        mimeType: mimeType ?? this.mimeType,
      );
}

/// Builds and commits Custom Albums (`source_type = 'custom'`) strictly from
/// newly downloaded, external, or Audio-Splicer-exported tracks.
class CustomAlbumBuilderService {
  CustomAlbumBuilderService({
    required this.libraryRepository,
    required this.storage,
  });

  final LibraryRepository libraryRepository;
  final LibraryStorage storage;

  /// Inspects an external audio file (reading embedded title/duration when
  /// available) to initialize a [CustomAlbumDraftTrack] without touching any
  /// existing library album.
  Future<CustomAlbumDraftTrack> inspectExternalFile(String filePath) async {
    final file = File(filePath);
    if (!await file.exists()) {
      throw StagedIntegrityException(
        'Selected audio file does not exist: $filePath',
        code: 'MISSING_FILE',
      );
    }

    final baseName = p.basename(filePath);
    final rawStem = p.basenameWithoutExtension(filePath);
    var title = rawStem
        .replaceAll(RegExp(r'[_-]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (title.isEmpty) title = 'Track';

    var durationMs = 0;
    try {
      final meta = readMetadata(file, getImage: false);
      if (meta.title != null && meta.title!.trim().isNotEmpty) {
        title = meta.title!.trim();
      }
      if (meta.duration != null) {
        durationMs = meta.duration!.inMilliseconds;
      }
    } catch (_) {}

    final mime = mimeTypeForAudioPath(filePath);
    if (mime == null || !isAllowedAudioMimeType(mime)) {
      throw StagedIntegrityException(
        'Unsupported audio file format: $baseName',
        code: 'UNSUPPORTED_CODEC',
      );
    }

    return CustomAlbumDraftTrack(
      sourceFilePath: filePath,
      title: title,
      customFileName: baseName,
      durationMs: durationMs,
      mimeType: normalizeAudioMimeType(mime),
    );
  }

  /// Validates external tracks, stages them into `incoming/custom-<uuid>/`,
  /// applies custom filenames + optional cover art, syncs embedded tags best-effort,
  /// hashes every file, and atomically commits the album with `source_type = 'custom'`.
  Future<Album> createCustomAlbum({
    required String albumTitle,
    required String artistName,
    required List<CustomAlbumDraftTrack> tracks,
    int? releaseYear,
    String? coverImagePath,
    DuplicatePolicy duplicatePolicy = DuplicatePolicy.keepBoth,
  }) async {
    final cleanTitle = albumTitle.trim();
    if (cleanTitle.isEmpty) {
      throw ArgumentError.value(albumTitle, 'albumTitle', 'must not be empty');
    }
    if (tracks.isEmpty) {
      throw ArgumentError.value(tracks, 'tracks', 'must contain at least 1 track');
    }

    final cleanArtist = artistName.trim().isEmpty
        ? kUnknownArtistName
        : artistName.trim().replaceAll(RegExp(r'\s+'), ' ');

    final sessionId = 'custom-${_uuid.v4()}';
    final stagingDir = await storage.createStagingDir(sessionId);

    try {
      String? coverRelative;
      String? coverExt;
      if (coverImagePath != null && coverImagePath.trim().isNotEmpty) {
        final srcCover = File(coverImagePath);
        if (await srcCover.exists()) {
          final len = await srcCover.length();
          if (len > kMaxCoverArtBytes) {
            throw const StagedIntegrityException(
              'Cover image exceeds 5 MiB limit.',
              code: 'COVER_TOO_LARGE',
            );
          }
          if (len > 0) {
            final ext = p
                .extension(srcCover.path)
                .toLowerCase()
                .replaceFirst('.', '');
            coverExt = (ext == 'png' || ext == 'webp') ? ext : 'jpg';
            coverRelative = 'cover.$coverExt';
            final destCover = File(p.join(stagingDir.path, coverRelative));
            await srcCover.openRead().pipe(destCover.openWrite());
          }
        }
      }

      final stagedTracks = <StagedTrack>[];
      for (var i = 0; i < tracks.length; i++) {
        final draft = tracks[i];
        final srcFile = File(draft.sourceFilePath);
        if (!await srcFile.exists()) {
          throw StagedIntegrityException(
            'Audio file not found: ${draft.sourceFilePath}',
            code: 'MISSING_FILE',
          );
        }

        // Guard against pulling files already inside BurnDrop's committed library/.
        final absSource = p.normalize(p.absolute(srcFile.path));
        final absLibrary = p.normalize(p.absolute(storage.libraryRoot.path));
        if (p.isWithin(absLibrary, absSource)) {
          throw const StorageSecurityException(
            'Custom albums only accept newly downloaded, external, or spliced files — use Playlists for existing library songs.',
          );
        }

        final rawMime = draft.mimeType ?? mimeTypeForAudioPath(srcFile.path);
        if (rawMime == null || !isAllowedAudioMimeType(rawMime)) {
          throw StagedIntegrityException(
            'Unsupported audio file format: ${srcFile.path}',
            code: 'UNSUPPORTED_CODEC',
          );
        }
        final mime = normalizeAudioMimeType(rawMime);
        final ext = safeExtensionForAudio(
          mimeType: mime,
          originalFilename: srcFile.path,
        );

        final partRel = 'tracks/$i.$ext';
        final partFile = File(p.join(stagingDir.path, 'tracks', '$i.$ext'));
        await srcFile.openRead().pipe(partFile.openWrite());

        final trackTitle = draft.title.trim().isEmpty
            ? 'Track ${i + 1}'
            : draft.title.trim();

        // Sync embedded metadata tags onto the staged copy before hashing.
        try {
          updateMetadata(partFile, (metadata) {
            metadata.setTitle(trackTitle);
            metadata.setArtist(cleanArtist);
            metadata.setAlbum(cleanTitle);
            metadata.setTrackNumber(i + 1);
            metadata.setCD(1, 1);
            if (releaseYear != null && releaseYear > 0) {
              metadata.setYear(DateTime(releaseYear));
            }
          });
        } catch (_) {}

        final stats = await LibraryStorage.measureAndHashFile(partFile);
        final requestedFileName = draft.customFileName.trim().isEmpty
            ? '$trackTitle.$ext'
            : draft.customFileName.trim();

        stagedTracks.add(
          StagedTrack(
            stagedRelativePath: partRel,
            originalFilename: requestedFileName,
            title: trackTitle,
            mimeType: mime,
            fileSizeBytes: stats.fileSizeBytes,
            sha256: stats.sha256,
            discNumber: 1,
            trackNumber: i + 1,
            durationMs: draft.durationMs,
          ),
        );
      }

      final commit = StagedAlbumCommit(
        stagingDirPath: stagingDir.path,
        artistName: cleanArtist,
        albumTitle: cleanTitle,
        releaseYear: releaseYear,
        coverStagedRelativePath: coverRelative,
        coverExtension: coverExt,
        isCustom: true,
        tracks: stagedTracks,
        duplicatePolicy: duplicatePolicy,
      );

      final committed = await libraryRepository.commitStagedAlbum(commit);

      // Apply user's exact custom filename (without forced NN_TT_ prefix if they
      // specified a custom name) so on-disk filename matches what they typed.
      AlbumDetail? latest;
      final committedDetail = await libraryRepository.getAlbum(committed.id);
      if (committedDetail != null) {
        for (var i = 0; i < committedDetail.tracks.length && i < tracks.length; i++) {
          final requested = tracks[i].customFileName.trim();
          if (requested.isNotEmpty) {
            final t = committedDetail.tracks[i];
            latest = await libraryRepository.updateTrackMetadata(
              TrackMetadataUpdate(
                trackId: t.id,
                title: t.title,
                discNumber: t.discNumber,
                trackNumber: t.trackNumber,
                newFileName: requested,
              ),
            );
          }
        }
      }

      return latest?.album ?? committed;
    } catch (_) {
      await storage.deleteIncomingSessionDir(sessionId);
      rethrow;
    }
  }
}
