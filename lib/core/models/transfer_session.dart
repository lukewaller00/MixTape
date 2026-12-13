import 'package:meta/meta.dart';

enum TransferDirection {
  send('send'),
  receive('receive');

  const TransferDirection(this.dbValue);
  final String dbValue;

  static TransferDirection fromDb(String v) => TransferDirection.values
      .firstWhere((e) => e.dbValue == v, orElse: () => TransferDirection.receive);
}

/// Exact persisted state values for `transfer_sessions.state`
/// (`docs/ARCHITECTURE.md` §4).
abstract final class TransferSessionStates {
  static const String idle = 'idle';
  static const String readyToBurn = 'readyToBurn';
  static const String readyToReceive = 'readyToReceive';
  static const String proximityLockOn = 'proximityLockOn';
  static const String bleHandshake = 'bleHandshake';
  static const String transportNegotiation = 'transportNegotiation';
  static const String dataPlaneConnecting = 'dataPlaneConnecting';
  static const String burning = 'burning';
  static const String verifying = 'verifying';
  static const String pausedResumable = 'pausedResumable';
  static const String completed = 'completed';
  static const String failed = 'failed';
  static const String cancelled = 'cancelled';

  static const Set<String> all = {
    idle,
    readyToBurn,
    readyToReceive,
    proximityLockOn,
    bleHandshake,
    transportNegotiation,
    dataPlaneConnecting,
    burning,
    verifying,
    pausedResumable,
    completed,
    failed,
    cancelled,
  };

  /// States in which staging `.part` files are preserved for resume.
  static const Set<String> resumable = {
    dataPlaneConnecting,
    burning,
    verifying,
    pausedResumable,
  };

  static const Set<String> terminal = {
    completed,
    failed,
    cancelled,
  };
}

/// Row model for the `transfer_sessions` table (`docs/ARCHITECTURE.md` §4).
@immutable
class TransferSessionRecord {
  const TransferSessionRecord({
    required this.sessionId,
    required this.direction,
    required this.albumTitle,
    required this.state,
    required this.createdAt,
    required this.updatedAt,
    required this.expiresAt,
    this.peerName,
    this.peerOs,
    this.albumId,
    this.contentFingerprint,
    this.resumeFileIndex = 0,
    this.resumeByteOffset = 0,
    this.totalBytes = 0,
    this.bytesTransferred = 0,
    this.stagingDir,
    this.manifestJson,
    this.errorCode,
    this.errorMessage,
  });

  final String sessionId;
  final TransferDirection direction;
  final String? peerName;

  /// `'ios'`, `'android'`, or `'unknown'`.
  final String? peerOs;

  /// Source album id (send) or committed album id (receive, once completed).
  final String? albumId;
  final String albumTitle;
  final String? contentFingerprint;

  /// One of [TransferSessionStates].
  final String state;
  final int resumeFileIndex;
  final int resumeByteOffset;
  final int totalBytes;
  final int bytesTransferred;

  /// Relative directory name beneath `incomingRoot` (typically `<session_uuid>`).
  final String? stagingDir;
  final String? manifestJson;
  final String? errorCode;
  final String? errorMessage;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime expiresAt;

  bool get isResumable =>
      TransferSessionStates.resumable.contains(state) &&
      DateTime.now().toUtc().isBefore(expiresAt);

  TransferSessionRecord copyWith({
    String? peerName,
    String? peerOs,
    String? albumId,
    String? albumTitle,
    String? contentFingerprint,
    String? state,
    int? resumeFileIndex,
    int? resumeByteOffset,
    int? totalBytes,
    int? bytesTransferred,
    String? stagingDir,
    String? manifestJson,
    String? errorCode,
    String? errorMessage,
    DateTime? updatedAt,
    DateTime? expiresAt,
  }) =>
      TransferSessionRecord(
        sessionId: sessionId,
        direction: direction,
        peerName: peerName ?? this.peerName,
        peerOs: peerOs ?? this.peerOs,
        albumId: albumId ?? this.albumId,
        albumTitle: albumTitle ?? this.albumTitle,
        contentFingerprint: contentFingerprint ?? this.contentFingerprint,
        state: state ?? this.state,
        resumeFileIndex: resumeFileIndex ?? this.resumeFileIndex,
        resumeByteOffset: resumeByteOffset ?? this.resumeByteOffset,
        totalBytes: totalBytes ?? this.totalBytes,
        bytesTransferred: bytesTransferred ?? this.bytesTransferred,
        stagingDir: stagingDir ?? this.stagingDir,
        manifestJson: manifestJson ?? this.manifestJson,
        errorCode: errorCode ?? this.errorCode,
        errorMessage: errorMessage ?? this.errorMessage,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        expiresAt: expiresAt ?? this.expiresAt,
      );

  @override
  bool operator ==(Object other) =>
      other is TransferSessionRecord &&
      other.sessionId == sessionId &&
      other.direction == direction &&
      other.peerName == peerName &&
      other.peerOs == peerOs &&
      other.albumId == albumId &&
      other.albumTitle == albumTitle &&
      other.contentFingerprint == contentFingerprint &&
      other.state == state &&
      other.resumeFileIndex == resumeFileIndex &&
      other.resumeByteOffset == resumeByteOffset &&
      other.totalBytes == totalBytes &&
      other.bytesTransferred == bytesTransferred &&
      other.stagingDir == stagingDir &&
      other.manifestJson == manifestJson &&
      other.errorCode == errorCode &&
      other.errorMessage == errorMessage &&
      other.createdAt == createdAt &&
      other.updatedAt == updatedAt &&
      other.expiresAt == expiresAt;

  @override
  int get hashCode => Object.hash(
        sessionId,
        direction,
        peerName,
        peerOs,
        albumId,
        albumTitle,
        contentFingerprint,
        state,
        resumeFileIndex,
        resumeByteOffset,
        totalBytes,
        bytesTransferred,
        stagingDir,
        manifestJson,
        errorCode,
        errorMessage,
        createdAt,
        updatedAt,
        expiresAt,
      );
}
