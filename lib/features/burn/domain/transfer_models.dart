/// Immutable transfer domain models shared by the orchestrator, controller,
/// and presentation layer.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:burn_transport/burn_transport.dart';
import 'package:meta/meta.dart';

import '../../../core/audio/audio_codec_policy.dart';
import '../../../core/models/models.dart';
import 'protocol_constants.dart';
import 'transfer_state.dart';

/// Thrown when an `ALBUM_OFFER` manifest violates schema, size, MIME, or
/// fingerprint rules.
class ManifestValidationException implements Exception {
  const ManifestValidationException(
    this.message, {
    this.errorCode = TransferErrorCode.protocolViolation,
  });

  final String message;
  final TransferErrorCode errorCode;

  @override
  String toString() =>
      'ManifestValidationException(${errorCode.wireName}): $message';
}

const Set<String> kAllowedCoverMimeTypes = {
  'image/jpeg',
  'image/png',
  'image/webp',
};

final RegExp _sha256Hex = RegExp(r'^[0-9a-f]{64}$');

/// One entry of the ordered `tracks` array inside `ALBUM_OFFER` JSON
/// (`docs/TRANSFER_PROTOCOL.md` §5).
@immutable
class AlbumOfferTrack {
  const AlbumOfferTrack({
    required this.index,
    required this.title,
    required this.mimeType,
    required this.sizeBytes,
    required this.sha256,
    this.discNumber = 1,
    this.trackNumber = 1,
    this.durationMs = 0,
  });

  final int index;
  final int discNumber;
  final int trackNumber;
  final String title;
  final int durationMs;
  final String mimeType;
  final int sizeBytes;

  /// Lowercase 64-char hex SHA-256 of the full audio file.
  final String sha256;

  /// Synthesizes a safe pseudo-filename purely for MIME-based extension lookup.
  /// Never derived from peer filesystem paths.
  String get safeSyntheticFilename {
    final ext = safeExtensionForAudio(
      mimeType: mimeType,
      originalFilename: '',
    );
    return 'track_$index.$ext';
  }

  Map<String, Object?> toJson() => {
        'index': index,
        'disc_number': discNumber,
        'track_number': trackNumber,
        'title': title,
        'duration_ms': durationMs,
        'mime_type': mimeType,
        'size_bytes': sizeBytes,
        'sha256': sha256.toLowerCase(),
      };

  factory AlbumOfferTrack.fromJson(Map<String, Object?> json) {
    T req<T>(String key) {
      final v = json[key];
      if (v is! T) {
        throw ManifestValidationException('track.$key missing or wrong type');
      }
      return v;
    }

    int optInt(String key, int fallback) {
      final v = json[key];
      return v is int ? v : fallback;
    }

    return AlbumOfferTrack(
      index: req<int>('index'),
      discNumber: optInt('disc_number', 1),
      trackNumber: optInt('track_number', 1),
      title: req<String>('title'),
      durationMs: optInt('duration_ms', 0),
      mimeType: req<String>('mime_type').trim().toLowerCase(),
      sizeBytes: req<int>('size_bytes'),
      sha256: req<String>('sha256').trim().toLowerCase(),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is AlbumOfferTrack &&
      other.index == index &&
      other.discNumber == discNumber &&
      other.trackNumber == trackNumber &&
      other.title == title &&
      other.durationMs == durationMs &&
      other.mimeType == mimeType &&
      other.sizeBytes == sizeBytes &&
      other.sha256 == sha256;

  @override
  int get hashCode => Object.hash(
        index,
        discNumber,
        trackNumber,
        title,
        durationMs,
        mimeType,
        sizeBytes,
        sha256,
      );
}

/// Validated `ALBUM_OFFER` JSON manifest (`docs/TRANSFER_PROTOCOL.md` §5).
@immutable
class AlbumOfferManifest {
  const AlbumOfferManifest({
    required this.sessionId,
    required this.artistName,
    required this.albumTitle,
    required this.contentFingerprint,
    required this.tracks,
    this.releaseYear,
    this.burnedFromName,
    this.coverMimeType,
  });

  final String sessionId;
  final String artistName;
  final String albumTitle;
  final int? releaseYear;
  final String? burnedFromName;
  final String contentFingerprint;
  final String? coverMimeType;
  final List<AlbumOfferTrack> tracks;

  int get totalBytes => tracks.fold(0, (sum, t) => sum + t.sizeBytes);
  int get trackCount => tracks.length;

  /// True when any track is OGG/Opus (not natively supported on iOS AVPlayer).
  bool get hasIosUnsupportedCodecsInAlbum =>
      hasIosUnsupportedCodecs(tracks.map((t) => t.mimeType));

  /// Convenience alias for presentation widgets.
  bool get hasIosUnsupportedCodec => hasIosUnsupportedCodecsInAlbum;
  String get artist => artistName;
  String get album => albumTitle;
  int? get year => releaseYear;
  List<AlbumOfferTrack> get files => tracks;

  /// Byte offset in the whole album stream where file [fileIndex] starts.
  int bytesBefore(int fileIndex) {
    var sum = 0;
    for (var i = 0; i < fileIndex && i < tracks.length; i++) {
      sum += tracks[i].sizeBytes;
    }
    return sum;
  }

  /// Maps validated [coverMimeType] to a safe cover extension (`png`/`jpg`/`webp`).
  String? get coverExtension => switch (coverMimeType) {
        'image/png' => 'png',
        'image/jpeg' => 'jpg',
        'image/webp' => 'webp',
        _ => null,
      };

  Map<String, Object?> toJson() => {
        'session_id': sessionId,
        'artist_name': artistName,
        'album_title': albumTitle,
        'release_year': releaseYear,
        'burned_from_name': burnedFromName,
        'content_fingerprint': contentFingerprint.toLowerCase(),
        'cover_mime_type': coverMimeType,
        'total_bytes': totalBytes,
        'tracks': [for (final t in tracks) t.toJson()],
      };

  String toJsonString() => jsonEncode(toJson());

  Uint8List toJsonBytes() => Uint8List.fromList(utf8.encode(toJsonString()));

  factory AlbumOfferManifest.fromJsonBytes(List<int> bytes) {
    if (bytes.length > BurnProtocol.maxManifestJsonBytes) {
      throw const ManifestValidationException('manifest JSON exceeds 2 MiB cap');
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(bytes));
    } on FormatException catch (e) {
      throw ManifestValidationException('manifest JSON malformed: ${e.message}');
    }
    if (decoded is! Map<String, Object?>) {
      throw const ManifestValidationException('manifest must be a JSON object');
    }
    return AlbumOfferManifest.fromJson(decoded);
  }

  factory AlbumOfferManifest.fromJson(Map<String, Object?> json) {
    final tracksJson = json['tracks'];
    if (tracksJson is! List) {
      throw const ManifestValidationException('tracks array missing');
    }
    final tracks = <AlbumOfferTrack>[
      for (final entry in tracksJson)
        if (entry is Map<String, Object?>)
          AlbumOfferTrack.fromJson(entry)
        else
          throw const ManifestValidationException('track entry must be an object'),
    ];

    String reqStr(String key) {
      final v = json[key];
      if (v is! String) {
        throw ManifestValidationException('$key missing or not a string');
      }
      return v;
    }

    final manifest = AlbumOfferManifest(
      sessionId: reqStr('session_id'),
      artistName: reqStr('artist_name'),
      albumTitle: reqStr('album_title'),
      releaseYear: json['release_year'] is int ? json['release_year']! as int : null,
      burnedFromName: json['burned_from_name'] is String
          ? json['burned_from_name']! as String
          : null,
      contentFingerprint: reqStr('content_fingerprint').trim().toLowerCase(),
      coverMimeType: json['cover_mime_type'] is String
          ? (json['cover_mime_type']! as String).trim().toLowerCase()
          : null,
      tracks: tracks,
    );

    final declaredTotal = json['total_bytes'];
    if (declaredTotal is int && declaredTotal != manifest.totalBytes) {
      throw const ManifestValidationException(
        'declared total_bytes does not match sum of track sizes',
      );
    }

    manifest.validate();
    return manifest;
  }

  /// Validates all structural, MIME, size, and `burndrop-fp-v1` fingerprint rules.
  void validate() {
    if (tracks.isEmpty) {
      throw const ManifestValidationException('album has zero tracks');
    }
    if (tracks.length > BurnProtocol.maxTracks) {
      throw ManifestValidationException(
        'track count ${tracks.length} exceeds cap ${BurnProtocol.maxTracks}',
      );
    }
    for (final s in [sessionId, artistName, albumTitle, burnedFromName ?? '']) {
      if (s.length > BurnProtocol.maxTextLength) {
        throw const ManifestValidationException('text field exceeds length cap');
      }
    }
    if (artistName.trim().isEmpty || albumTitle.trim().isEmpty) {
      throw const ManifestValidationException(
        'artist_name and album_title must be non-empty',
      );
    }
    if (!_sha256Hex.hasMatch(contentFingerprint)) {
      throw const ManifestValidationException(
        'content_fingerprint must be 64 lowercase hex chars',
      );
    }
    if (coverMimeType != null &&
        coverMimeType!.isNotEmpty &&
        !kAllowedCoverMimeTypes.contains(coverMimeType)) {
      throw ManifestValidationException(
        'disallowed cover_mime_type: $coverMimeType',
        errorCode: TransferErrorCode.unsupportedCodec,
      );
    }

    var total = 0;
    for (var i = 0; i < tracks.length; i++) {
      final t = tracks[i];
      if (t.index != i) {
        throw ManifestValidationException(
          'track index must be sequential 0..n-1 (expected $i, got ${t.index})',
        );
      }
      if (t.discNumber < 1 || t.trackNumber < 0 || t.durationMs < 0) {
        throw ManifestValidationException('track $i has invalid numbering/duration');
      }
      if (t.sizeBytes < 0 || t.sizeBytes > BurnProtocol.maxFileBytes) {
        throw ManifestValidationException('track $i size_bytes out of range');
      }
      if (!_sha256Hex.hasMatch(t.sha256)) {
        throw ManifestValidationException('track $i sha256 malformed');
      }
      if (!isAllowedAudioMimeType(t.mimeType)) {
        throw ManifestValidationException(
          'track $i MIME type not allowlisted: ${t.mimeType}',
          errorCode: TransferErrorCode.unsupportedCodec,
        );
      }
      if (t.title.length > BurnProtocol.maxTextLength) {
        throw ManifestValidationException('track $i title exceeds length cap');
      }
      total += t.sizeBytes;
    }

    if (total > BurnProtocol.maxAlbumBytes) {
      throw const ManifestValidationException('album total_bytes exceeds cap');
    }

    final expectedFp = computeContentFingerprint(
      tracks.map((t) => (sha256: t.sha256, fileSizeBytes: t.sizeBytes)),
    );
    if (expectedFp != contentFingerprint) {
      throw const ManifestValidationException(
        'content_fingerprint does not match canonical burndrop-fp-v1 digest',
      );
    }
  }

  @override
  bool operator ==(Object other) =>
      other is AlbumOfferManifest &&
      other.sessionId == sessionId &&
      other.artistName == artistName &&
      other.albumTitle == albumTitle &&
      other.releaseYear == releaseYear &&
      other.burnedFromName == burnedFromName &&
      other.contentFingerprint == contentFingerprint &&
      other.coverMimeType == coverMimeType &&
      _listEquals(other.tracks, tracks);

  @override
  int get hashCode => Object.hash(
        sessionId,
        artistName,
        albumTitle,
        releaseYear,
        burnedFromName,
        contentFingerprint,
        coverMimeType,
        tracks.length,
      );
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Complete `0x02 ALBUM_OFFER` payload: validated manifest + optional cover bytes.
@immutable
class AlbumOffer {
  const AlbumOffer({required this.manifest, this.coverBytes});

  final AlbumOfferManifest manifest;
  final Uint8List? coverBytes;
}

/// Decoded `0x03 OFFER_ACCEPT` payload (fixed 12 bytes).
@immutable
class OfferAccept {
  const OfferAccept({
    required this.accepted,
    required this.duplicatePolicy,
    required this.resumeFileIndex,
    required this.resumeByteOffset,
  });

  const OfferAccept.decline()
      : accepted = false,
        duplicatePolicy = DuplicatePolicy.keepBoth,
        resumeFileIndex = 0,
        resumeByteOffset = 0;

  final bool accepted;
  final DuplicatePolicy duplicatePolicy;
  final int resumeFileIndex;
  final int resumeByteOffset;

  @override
  bool operator ==(Object other) =>
      other is OfferAccept &&
      other.accepted == accepted &&
      other.duplicatePolicy == duplicatePolicy &&
      other.resumeFileIndex == resumeFileIndex &&
      other.resumeByteOffset == resumeByteOffset;

  @override
  int get hashCode => Object.hash(
        accepted,
        duplicatePolicy,
        resumeFileIndex,
        resumeByteOffset,
      );
}

/// Convenience aliases matching earlier naming in UI drafts.
typedef AlbumManifest = AlbumOfferManifest;
typedef TransferProgress = TransferProgressSnapshot;

/// Live progress snapshot emitted during `burning` & `verifying`.
@immutable
class TransferProgressSnapshot {
  const TransferProgressSnapshot({
    required this.totalBytes,
    required this.transferredBytes,
    required this.currentFileIndex,
    required this.fileCount,
    this.currentTrackTitle = '',
    this.currentFileBytes = 0,
    this.currentFileSize = 0,
    this.bytesPerSecond = 0,
  });

  static const TransferProgressSnapshot zero = TransferProgressSnapshot(
    totalBytes: 0,
    transferredBytes: 0,
    currentFileIndex: 0,
    fileCount: 0,
  );

  final int totalBytes;
  final int transferredBytes;
  final int currentFileIndex;
  final int fileCount;
  final String currentTrackTitle;
  final int currentFileBytes;
  final int currentFileSize;
  final double bytesPerSecond;

  double get fraction =>
      totalBytes <= 0 ? 0.0 : (transferredBytes / totalBytes).clamp(0.0, 1.0);

  int get percent => (fraction * 100).round().clamp(0, 100);

  double get megabytesPerSecond => bytesPerSecond / (1024 * 1024);

  Duration? get eta {
    if (bytesPerSecond <= 0) return null;
    final remaining = totalBytes - transferredBytes;
    if (remaining <= 0) return Duration.zero;
    return Duration(milliseconds: (remaining / bytesPerSecond * 1000).round());
  }

  TransferProgressSnapshot copyWith({
    int? totalBytes,
    int? transferredBytes,
    int? currentFileIndex,
    int? fileCount,
    String? currentTrackTitle,
    int? currentFileBytes,
    int? currentFileSize,
    double? bytesPerSecond,
  }) =>
      TransferProgressSnapshot(
        totalBytes: totalBytes ?? this.totalBytes,
        transferredBytes: transferredBytes ?? this.transferredBytes,
        currentFileIndex: currentFileIndex ?? this.currentFileIndex,
        fileCount: fileCount ?? this.fileCount,
        currentTrackTitle: currentTrackTitle ?? this.currentTrackTitle,
        currentFileBytes: currentFileBytes ?? this.currentFileBytes,
        currentFileSize: currentFileSize ?? this.currentFileSize,
        bytesPerSecond: bytesPerSecond ?? this.bytesPerSecond,
      );

  @override
  String toString() =>
      'TransferProgressSnapshot($transferredBytes/$totalBytes, track ${currentFileIndex + 1}/$fileCount)';
}

/// Exact byte checkpoint from which a transfer resumes.
@immutable
class ResumePoint {
  const ResumePoint(this.fileIndex, this.byteOffset);
  static const ResumePoint start = ResumePoint(0, 0);

  final int fileIndex;
  final int byteOffset;

  @override
  bool operator ==(Object other) =>
      other is ResumePoint &&
      other.fileIndex == fileIndex &&
      other.byteOffset == byteOffset;

  @override
  int get hashCode => Object.hash(fileIndex, byteOffset);

  @override
  String toString() => 'ResumePoint(file=$fileIndex, offset=$byteOffset)';
}

/// Failure detail surfaced to UI and persisted on `transfer_sessions`.
@immutable
class TransferFailure {
  const TransferFailure(this.code, this.message);

  final TransferErrorCode code;
  final String message;

  @override
  String toString() => '${code.wireName}: $message';
}

/// Result of a completed receiver burn.
@immutable
class ReceivedAlbumResult {
  const ReceivedAlbumResult({
    required this.sessionId,
    required this.album,
    required this.manifest,
    this.replacedAlbumId,
    this.sasCode,
  });

  final String sessionId;
  final Album album;
  final AlbumOfferManifest manifest;
  final String? replacedAlbumId;
  final String? sasCode;
}

/// Result of a completed sender burn.
@immutable
class SendAlbumResult {
  const SendAlbumResult({
    required this.sessionId,
    required this.bytesSent,
    required this.summary,
    this.sasCode,
  });

  final String sessionId;
  final int bytesSent;
  final String summary;
  final String? sasCode;
}

/// Pending incoming offer surfaced to the receiver UI for confirmation /
/// duplicate album resolution before streaming starts.
@immutable
class PendingIncomingOffer {
  const PendingIncomingOffer({
    required this.sessionId,
    required this.offer,
    required this.isResume,
    required this.hasIosUnsupportedCodecs,
    this.existingDuplicateAlbumId,
    this.peerName,
    this.sasCode,
  });

  final String sessionId;
  final AlbumOffer offer;
  final bool isResume;
  final bool hasIosUnsupportedCodecs;
  final String? existingDuplicateAlbumId;
  final String? peerName;
  final String? sasCode;

  bool get isDuplicate => existingDuplicateAlbumId != null;
}

/// Top-level immutable state exposed by `burnControllerProvider` to `@flutter-ui`.
@immutable
class BurnSessionState {
  const BurnSessionState({
    this.state = TransferState.idle,
    this.direction,
    this.sessionId,
    this.albumId,
    this.albumTitle,
    this.artistName,
    this.trackCount = 0,
    this.totalBytes = 0,
    this.coverFilePath,
    this.coverBytes,
    this.peerName,
    this.peerOs,
    this.proximityTriggerTier,
    this.proximityDistanceMeters,
    this.transportLabel,
    this.sasCode,
    this.qrPayload,
    this.endpointHint,
    this.hotspotSsid,
    this.autoAcceptReceive = false,
    this.resumeFileIndex = 0,
    this.progress = TransferProgressSnapshot.zero,
    this.discoveredPeers = const [],
    this.resumableSessions = const [],
    this.pendingOffer,
    this.completedAlbum,
    this.failure,
    this.capabilities,
    this.permissionStatus,
    this.statusDetail,
  });

  final TransferState state;
  final TransferDirection? direction;
  final String? sessionId;
  final String? albumId;
  final String? albumTitle;
  final String? artistName;
  final int trackCount;
  final int totalBytes;
  final String? coverFilePath;
  final Uint8List? coverBytes;
  final String? peerName;
  final PeerOs? peerOs;

  /// `'uwb'` or `'ble_rssi_tap'` when triggered via proximity lock-on.
  final String? proximityTriggerTier;
  final double? proximityDistanceMeters;
  final String? transportLabel;

  /// 6-digit Short Authentication String shown during non-OOB Radar/LAN burns.
  final String? sasCode;

  /// `BURN1:...` payload rendered by `qr_flutter` on the Sender screen.
  final String? qrPayload;
  final String? endpointHint;
  final String? hotspotSsid;
  final bool autoAcceptReceive;
  final int resumeFileIndex;
  final TransferProgressSnapshot progress;
  final List<DiscoveredPeer> discoveredPeers;
  final List<TransferSessionRecord> resumableSessions;
  final PendingIncomingOffer? pendingOffer;
  final Album? completedAlbum;
  final TransferFailure? failure;
  final NativeCapabilities? capabilities;
  final PermissionStatusResult? permissionStatus;
  final String? statusDetail;

  bool get isSending => direction == TransferDirection.send;
  bool get isReceiving => direction == TransferDirection.receive;
  bool get isDiscovering =>
      state == TransferState.readyToBurn ||
      state == TransferState.readyToReceive;
  bool get needsPermissions {
    final p = permissionStatus;
    if (p != null) {
      return !p.bluetoothGranted && !p.nearbyWifiGranted;
    }
    final c = capabilities;
    if (c != null) {
      return !c.bluetoothGranted && !c.nearbyWifiGranted;
    }
    return false;
  }

  static const Object _unset = Object();

  BurnSessionState copyWith({
    TransferState? state,
    Object? direction = _unset,
    Object? sessionId = _unset,
    Object? albumId = _unset,
    Object? albumTitle = _unset,
    Object? artistName = _unset,
    int? trackCount,
    int? totalBytes,
    Object? coverFilePath = _unset,
    Object? coverBytes = _unset,
    Object? peerName = _unset,
    Object? peerOs = _unset,
    Object? proximityTriggerTier = _unset,
    Object? proximityDistanceMeters = _unset,
    Object? transportLabel = _unset,
    Object? sasCode = _unset,
    Object? qrPayload = _unset,
    Object? endpointHint = _unset,
    Object? hotspotSsid = _unset,
    bool? autoAcceptReceive,
    int? resumeFileIndex,
    TransferProgressSnapshot? progress,
    List<DiscoveredPeer>? discoveredPeers,
    List<TransferSessionRecord>? resumableSessions,
    Object? pendingOffer = _unset,
    Object? completedAlbum = _unset,
    Object? failure = _unset,
    Object? capabilities = _unset,
    Object? permissionStatus = _unset,
    Object? statusDetail = _unset,
  }) =>
      BurnSessionState(
        state: state ?? this.state,
        direction: identical(direction, _unset)
            ? this.direction
            : direction as TransferDirection?,
        sessionId: identical(sessionId, _unset)
            ? this.sessionId
            : sessionId as String?,
        albumId:
            identical(albumId, _unset) ? this.albumId : albumId as String?,
        albumTitle: identical(albumTitle, _unset)
            ? this.albumTitle
            : albumTitle as String?,
        artistName: identical(artistName, _unset)
            ? this.artistName
            : artistName as String?,
        trackCount: trackCount ?? this.trackCount,
        totalBytes: totalBytes ?? this.totalBytes,
        coverFilePath: identical(coverFilePath, _unset)
            ? this.coverFilePath
            : coverFilePath as String?,
        coverBytes: identical(coverBytes, _unset)
            ? this.coverBytes
            : coverBytes as Uint8List?,
        peerName:
            identical(peerName, _unset) ? this.peerName : peerName as String?,
        peerOs: identical(peerOs, _unset) ? this.peerOs : peerOs as PeerOs?,
        proximityTriggerTier: identical(proximityTriggerTier, _unset)
            ? this.proximityTriggerTier
            : proximityTriggerTier as String?,
        proximityDistanceMeters: identical(proximityDistanceMeters, _unset)
            ? this.proximityDistanceMeters
            : proximityDistanceMeters as double?,
        transportLabel: identical(transportLabel, _unset)
            ? this.transportLabel
            : transportLabel as String?,
        sasCode:
            identical(sasCode, _unset) ? this.sasCode : sasCode as String?,
        qrPayload: identical(qrPayload, _unset)
            ? this.qrPayload
            : qrPayload as String?,
        endpointHint: identical(endpointHint, _unset)
            ? this.endpointHint
            : endpointHint as String?,
        hotspotSsid: identical(hotspotSsid, _unset)
            ? this.hotspotSsid
            : hotspotSsid as String?,
        autoAcceptReceive: autoAcceptReceive ?? this.autoAcceptReceive,
        resumeFileIndex: resumeFileIndex ?? this.resumeFileIndex,
        progress: progress ?? this.progress,
        discoveredPeers: discoveredPeers ?? this.discoveredPeers,
        resumableSessions: resumableSessions ?? this.resumableSessions,
        pendingOffer: identical(pendingOffer, _unset)
            ? this.pendingOffer
            : pendingOffer as PendingIncomingOffer?,
        completedAlbum: identical(completedAlbum, _unset)
            ? this.completedAlbum
            : completedAlbum as Album?,
        failure: identical(failure, _unset)
            ? this.failure
            : failure as TransferFailure?,
        capabilities: identical(capabilities, _unset)
            ? this.capabilities
            : capabilities as NativeCapabilities?,
        permissionStatus: identical(permissionStatus, _unset)
            ? this.permissionStatus
            : permissionStatus as PermissionStatusResult?,
        statusDetail: identical(statusDetail, _unset)
            ? this.statusDetail
            : statusDetail as String?,
      );
}
