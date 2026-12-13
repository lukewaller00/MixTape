/// Ports bridging the transfer engine to `@flutter-core`'s library storage,
/// Drift repositories, and OS free-space checks.
library;

import 'dart:io';
import 'dart:typed_data';

import '../../../core/models/models.dart';
import '../../../core/storage/library_storage.dart';
import 'protocol_constants.dart';
import 'transfer_models.dart';

/// Prepared outgoing album: validated wire manifest + resolved track files +
/// optional cover bytes (capped at 5 MiB).
class OutgoingAlbum {
  const OutgoingAlbum({
    required this.albumId,
    required this.manifest,
    required this.trackFiles,
    this.coverBytes,
  });

  final String albumId;
  final AlbumOfferManifest manifest;

  /// Resolved readable audio files aligned 1:1 with `manifest.tracks`.
  final List<File> trackFiles;
  final Uint8List? coverBytes;
}

/// Optional free-space probe returning available bytes on the volume hosting
/// [directory], or `null` when unavailable.
typedef FreeSpaceProbe = Future<int?> Function(Directory directory);

/// Adapter interface connecting [TransferOrchestrator] to the local library.
abstract interface class BurnLibraryGateway {
  Future<OutgoingAlbum> loadOutgoingAlbum({
    required String albumId,
    required String sessionId,
    required String burnedFromName,
  });

  Future<String?> findExistingAlbumIdByFingerprint(String contentFingerprint);

  Future<Album> commitStagedAlbum(StagedAlbumCommit commit);
}

/// Production [BurnLibraryGateway] backed by Drift [LibraryRepository] and
/// sandboxed [LibraryStorage].
class DriftBurnLibraryGateway implements BurnLibraryGateway {
  const DriftBurnLibraryGateway({
    required this.libraryRepository,
    required this.storage,
  });

  final LibraryRepository libraryRepository;
  final LibraryStorage storage;

  @override
  Future<OutgoingAlbum> loadOutgoingAlbum({
    required String albumId,
    required String sessionId,
    required String burnedFromName,
  }) async {
    final detail = await libraryRepository.getAlbum(albumId);
    if (detail == null) {
      throw StateError('Album not found: $albumId');
    }
    if (detail.tracks.isEmpty) {
      throw StateError('Album "$albumId" has no tracks to burn.');
    }

    final files = <File>[];
    final offerTracks = <AlbumOfferTrack>[];

    for (var i = 0; i < detail.tracks.length; i++) {
      final track = detail.tracks[i];
      final file = storage.resolveLibraryFile(track.filePath);
      if (!await file.exists()) {
        throw FileSystemException(
          'Track file missing from library sandbox',
          file.path,
        );
      }
      final actualLen = await file.length();
      final sha = track.sha256.length == 64
          ? track.sha256.toLowerCase()
          : await LibraryStorage.computeFileSha256(file);

      files.add(file);
      offerTracks.add(
        AlbumOfferTrack(
          index: i,
          discNumber: track.discNumber,
          trackNumber: track.trackNumber,
          title: track.title,
          durationMs: track.durationMs,
          mimeType: track.mimeType,
          sizeBytes: actualLen,
          sha256: sha,
        ),
      );
    }

    Uint8List? coverBytes;
    String? coverMime;
    final coverRel = detail.album.coverPath;
    if (coverRel != null && coverRel.isNotEmpty) {
      final coverFile = storage.resolveLibraryFile(coverRel);
      if (await coverFile.exists()) {
        final len = await coverFile.length();
        if (len > 0 && len <= BurnProtocol.maxCoverBytes) {
          coverBytes = await coverFile.readAsBytes();
          coverMime = _inferCoverMime(coverBytes, coverRel);
        }
      }
    }

    final fingerprint = computeContentFingerprint(
      offerTracks.map((t) => (sha256: t.sha256, fileSizeBytes: t.sizeBytes)),
    );

    final manifest = AlbumOfferManifest(
      sessionId: sessionId,
      artistName: detail.artist.name,
      albumTitle: detail.album.title,
      releaseYear: detail.album.releaseYear,
      burnedFromName: burnedFromName,
      contentFingerprint: fingerprint,
      coverMimeType: coverMime,
      tracks: offerTracks,
    )..validate();

    return OutgoingAlbum(
      albumId: detail.album.id,
      manifest: manifest,
      trackFiles: files,
      coverBytes: coverBytes,
    );
  }

  @override
  Future<String?> findExistingAlbumIdByFingerprint(
    String contentFingerprint,
  ) async {
    final matches = await libraryRepository.findByFingerprint(
      contentFingerprint,
    );
    return matches.isEmpty ? null : matches.first.id;
  }

  @override
  Future<Album> commitStagedAlbum(StagedAlbumCommit commit) =>
      libraryRepository.commitStagedAlbum(commit);

  static String _inferCoverMime(Uint8List bytes, String path) {
    if (bytes.length >= 4 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'image/png';
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return 'image/jpeg';
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'image/webp';
    }
    final lower = path.toLowerCase();
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    return 'image/jpeg';
  }
}
