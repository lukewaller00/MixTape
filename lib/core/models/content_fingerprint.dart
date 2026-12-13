/// Canonical album `content_fingerprint` computation.
///
/// Exact formula (`docs/ARCHITECTURE.md` §6):
/// 1. For each track `t`, form `"${t.sha256.toLowerCase()}:${t.fileSizeBytes}"`.
/// 2. Sort all entry strings lexicographically in ascending ASCII code-unit order.
/// 3. Join `["burndrop-fp-v1", ...sortedEntries]` with `'\n'` (NO trailing newline).
/// 4. Return lowercase 64-char hex SHA-256 of the UTF-8 bytes.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart' as crypto;
import 'package:meta/meta.dart';

import 'sort_key_normalizer.dart';

const String kContentFingerprintVersion = 'burndrop-fp-v1';

@immutable
class TrackHashSize {
  const TrackHashSize({required this.sha256, required this.fileSizeBytes});

  final String sha256;
  final int fileSizeBytes;
}

/// Namespace class matching `docs/WORK_ORDERS.md` WO-1 contract.
abstract final class ContentFingerprint {
  static String compute(Iterable<TrackHashSize> tracks) =>
      computeContentFingerprint(
        tracks.map((t) => (sha256: t.sha256, fileSizeBytes: t.fileSizeBytes)),
      );
}

/// Computes the canonical BurnDrop `content_fingerprint` for an album's tracks.
String computeContentFingerprint(
  Iterable<({String sha256, int fileSizeBytes})> tracks,
) {
  final entries = tracks
      .map((t) => '${t.sha256.toLowerCase()}:${t.fileSizeBytes}')
      .toList()
    ..sort();
  final payload = <String>[kContentFingerprintVersion, ...entries].join('\n');
  return crypto.sha256.convert(utf8.encode(payload)).toString();
}

/// Separate fast metadata pre-check key (never stored as `content_fingerprint`).
String computeQuickAlbumPrecheckKey({
  required String artistName,
  required String albumTitle,
  required int trackCount,
  required int totalBytes,
}) {
  final normArtist = foldLatinDiacritics(artistName.trim()).toLowerCase();
  final normAlbum = foldLatinDiacritics(albumTitle.trim()).toLowerCase();
  return '$normArtist|$normAlbum|$trackCount|$totalBytes';
}
