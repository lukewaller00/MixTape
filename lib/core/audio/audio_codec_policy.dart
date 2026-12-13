/// Supported DRM-free audio formats, MIME allowlist, and platform compatibility
/// checks (`docs/ARCHITECTURE.md` §9).
library;

import 'package:path/path.dart' as p;

/// Extension (lowercase without leading dot) → canonical MIME type.
const Map<String, String> kAllowedAudioExtensions = {
  'mp3': 'audio/mpeg',
  'm4a': 'audio/mp4',
  'aac': 'audio/aac',
  'flac': 'audio/flac',
  'wav': 'audio/wav',
  'aiff': 'audio/aiff',
  'aif': 'audio/aiff',
  'ogg': 'audio/ogg',
  'oga': 'audio/ogg',
  'opus': 'audio/opus',
};

/// Canonical MIME allowlist accepted on import and incoming transfer.
const Set<String> kAllowedAudioMimeTypes = {
  'audio/mpeg',
  'audio/mp3',
  'audio/mp4',
  'audio/x-m4a',
  'audio/m4a',
  'audio/aac',
  'audio/flac',
  'audio/x-flac',
  'audio/wav',
  'audio/x-wav',
  'audio/wave',
  'audio/aiff',
  'audio/x-aiff',
  'audio/ogg',
  'audio/opus',
};

/// MIME types that Android plays natively via ExoPlayer, but iOS `AVFoundation`
/// does NOT support natively in v1.
const Set<String> kIosUnsupportedMimeTypes = {
  'audio/ogg',
  'audio/opus',
};

/// Canonical MIME → safe file extension (without leading dot).
const Map<String, String> kMimeToExtension = {
  'audio/mpeg': 'mp3',
  'audio/mp3': 'mp3',
  'audio/mp4': 'm4a',
  'audio/x-m4a': 'm4a',
  'audio/m4a': 'm4a',
  'audio/aac': 'aac',
  'audio/flac': 'flac',
  'audio/x-flac': 'flac',
  'audio/wav': 'wav',
  'audio/x-wav': 'wav',
  'audio/wave': 'wav',
  'audio/aiff': 'aiff',
  'audio/x-aiff': 'aiff',
  'audio/ogg': 'ogg',
  'audio/opus': 'opus',
};

/// Maximum allowed cover art image payload (5 MiB, per TRANSFER_PROTOCOL).
const int kMaxCoverArtBytes = 5 * 1024 * 1024;

/// Maximum allowed JSON manifest payload (2 MiB).
const int kMaxManifestBytes = 2 * 1024 * 1024;

/// Returns `true` if [filePathOrName] has an allowlisted audio extension.
bool isSupportedAudioPath(String filePathOrName) {
  final ext = p.extension(filePathOrName).toLowerCase().replaceFirst('.', '');
  return kAllowedAudioExtensions.containsKey(ext);
}

/// Returns canonical MIME type for a filename/path, or `null` if unsupported.
String? mimeTypeForAudioPath(String filePathOrName) {
  final ext = p.extension(filePathOrName).toLowerCase().replaceFirst('.', '');
  return kAllowedAudioExtensions[ext];
}

/// Normalizes MIME variants (`audio/x-flac` → `audio/flac`, `audio/x-wav` → `audio/wav`, etc.).
String normalizeAudioMimeType(String mimeType) {
  switch (mimeType.trim().toLowerCase()) {
    case 'audio/mp3':
      return 'audio/mpeg';
    case 'audio/x-m4a':
    case 'audio/m4a':
      return 'audio/mp4';
    case 'audio/x-flac':
      return 'audio/flac';
    case 'audio/x-wav':
    case 'audio/wave':
      return 'audio/wav';
    case 'audio/x-aiff':
      return 'audio/aiff';
    default:
      return mimeType.trim().toLowerCase();
  }
}

/// Returns `true` if [mimeType] is on the allowlist.
bool isAllowedAudioMimeType(String mimeType) {
  return kAllowedAudioMimeTypes.contains(mimeType.trim().toLowerCase());
}

/// Safe extension for committed library track file. Prefers allowlisted MIME,
/// then falls back to allowlisted original filename extension, else `bin`.
String safeExtensionForAudio({
  required String mimeType,
  required String originalFilename,
}) {
  final byMime = kMimeToExtension[mimeType.trim().toLowerCase()];
  if (byMime != null) return byMime;
  final ext = p.extension(originalFilename).toLowerCase().replaceFirst('.', '');
  if (kAllowedAudioExtensions.containsKey(ext)) return ext;
  return 'dat';
}

/// Returns `true` if any track MIME in [mimeTypes] triggers the iOS OGG/Opus
/// compatibility warning (`docs/ARCHITECTURE.md` §9).
bool hasIosUnsupportedCodecs(Iterable<String> mimeTypes) {
  return mimeTypes.any(
    (m) => kIosUnsupportedMimeTypes.contains(normalizeAudioMimeType(m)),
  );
}
