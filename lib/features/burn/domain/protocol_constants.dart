/// Locked wire-level constants for the BurnDrop head-to-head transfer protocol.
///
/// Source of truth: `docs/TRANSFER_PROTOCOL.md` v1.1 & `docs/ARCHITECTURE.md` v1.1.
library;

import '../../../core/models/staged_album.dart';

abstract final class BurnProtocol {
  /// Protocol version carried in BLE INFO, HELLO frames, and QR codes.
  static const int version = 0x01;

  // --- Locked BLE GATT Service & Characteristic UUIDs (RFC 4122 v4) ---
  static const String bleServiceUuid = '8d2f4100-9c74-4b5e-a316-5f8e2c10d4a1';
  static const String bleInfoCharUuid = '8d2f4101-9c74-4b5e-a316-5f8e2c10d4a1';
  static const String bleHandshakeCharUuid =
      '8d2f4102-9c74-4b5e-a316-5f8e2c10d4a1';
  static const String bleControlCharUuid =
      '8d2f4103-9c74-4b5e-a316-5f8e2c10d4a1';
  static const String bleUwbConfigCharUuid =
      '8d2f4104-9c74-4b5e-a316-5f8e2c10d4a1';
  static const String bleCccdUuid = '00002902-0000-1000-8000-00805f9b34fb';

  /// BLE control fragmentation header flags & reassembly cap.
  static const int bleFragFlagStart = 0x01;
  static const int bleFragFlagEnd = 0x02;
  static const int bleFragHeaderBytes = 2;
  static const int bleMinPayloadMtu = 20;
  static const int bleMaxReassembledBytes = 4096;

  /// Bonjour / NSD service type for same-LAN data plane discovery.
  static const String mdnsServiceType = '_cdburn._tcp';

  /// MultipeerConnectivity service type (iOS <-> iOS AWDL).
  static const String multipeerServiceType = 'burnp2p';

  // --- Data-plane framing & size bounds ---
  /// Default chunk payload size for FILE_CHUNK frames (256 KiB).
  static const int chunkSize = 256 * 1024;

  /// Hard upper bound for a single FILE_CHUNK payload (1 MiB).
  static const int maxChunkSize = 1024 * 1024;

  /// Receiver emits FILE_ACK at least every [ackInterval] bytes and at EOF.
  static const int ackInterval = 1024 * 1024;

  /// Hard upper bound for outer `[len][type][payload]` frame length (16 MiB).
  static const int maxFrameLength = 16 * 1024 * 1024;

  /// Outer length prefix width (`uint32` big-endian).
  static const int lengthPrefixBytes = 4;

  /// Exact binary payload lengths for fixed-size frames.
  static const int helloPayloadBytes = 66;
  static const int offerAcceptPayloadBytes = 12;
  static const int fileAckPayloadBytes = 10;
  static const int fileChunkHeaderBytes = 14;

  /// Manifest & cover hard limits (`docs/TRANSFER_PROTOCOL.md` §5).
  static const int maxManifestJsonBytes = 2 * 1024 * 1024;
  static const int maxCoverBytes = 5 * 1024 * 1024;
  static const int maxTracks = 500;
  static const int maxFileBytes = 2 * 1024 * 1024 * 1024; // 2 GiB
  static const int maxAlbumBytes = 20 * 1024 * 1024 * 1024; // 20 GiB
  static const int maxTextLength = 512;

  /// Cryptographic primitive widths.
  static const int publicKeyBytes = 32;
  static const int sessionIdBytes = 16;
  static const int sessionNonceBytes = 4;
  static const int connectionNonceBytes = 16;
  static const int oobBlePskBytes = 32;
  static const int aeadKeyBytes = 32;
  static const int aeadNonceBytes = 12;
  static const int aeadTagBytes = 16;

  /// Domain separation strings for transcript hash & HKDF-SHA256.
  static const String transcriptPrefix = 'burndrop/v1';
  static const String hkdfKeysInfo = 'burndrop/v1/keys';
  static const String bleTranscriptPrefix = 'burndrop/v1/ble';
  static const String hkdfBleControlInfo = 'burndrop/v1/control';

  /// QR Burn Code URI prefix.
  static const String qrPrefix = 'BURN1:';

  /// Staging retention TTL for paused resumable sessions.
  static const Duration stagingRetention = Duration(hours: 24);

  /// Network timeouts.
  static const Duration connectTimeout = Duration(seconds: 15);
  static const Duration handshakeTimeout = Duration(seconds: 15);
  static const Duration offerDecisionTimeout = Duration(minutes: 3);
  static const Duration idleTimeout = Duration(seconds: 30);

  /// Proximity lock-on thresholds (Tier 1 / Tier 2).
  static const double uwbLockOnMeters = 0.15;
  static const double uwbApproachMeters = 0.25;
  static const Duration uwbSustain = Duration(milliseconds: 400);
  static const int rssiLockOnDbm = -48;
  static const Duration rssiSustain = Duration(milliseconds: 600);
  static const int rssiBumpDbm = -55;
  static const Duration rssiBumpSustain = Duration(milliseconds: 250);
  static const Duration bumpSkewWindow = Duration(milliseconds: 300);
}

/// Data-plane wire frame types (`[u32 BE len][u8 type][payload]`).
enum MessageType {
  hello(0x01),
  albumOffer(0x02),
  offerAccept(0x03),
  fileChunk(0x04),
  fileAck(0x05),
  burnComplete(0x06),
  error(0xFF);

  const MessageType(this.code);
  final int code;

  static MessageType? fromCode(int code) {
    for (final t in values) {
      if (t.code == code) return t;
    }
    return null;
  }
}

/// Locked `0xFF ERROR` frame codes (`docs/TRANSFER_PROTOCOL.md` §5).
enum TransferErrorCode {
  userCancelled(0x01, 'USER_CANCELLED'),
  diskFull(0x02, 'DISK_FULL'),
  unsupportedCodec(0x03, 'UNSUPPORTED_CODEC'),
  timeout(0x04, 'TIMEOUT'),
  hashMismatch(0x05, 'HASH_MISMATCH'),
  authFailed(0x06, 'AUTH_FAILED'),
  protocolViolation(0x07, 'PROTOCOL_VIOLATION'),
  sessionUnknown(0x08, 'SESSION_UNKNOWN'),
  versionMismatch(0x09, 'VERSION_MISMATCH'),
  offerDeclined(0x0A, 'OFFER_DECLINED'),
  internal(0x7F, 'INTERNAL');

  const TransferErrorCode(this.code, this.wireName);
  final int code;
  final String wireName;

  static TransferErrorCode fromCode(int code) {
    for (final c in values) {
      if (c.code == code) return c;
    }
    return TransferErrorCode.internal;
  }
}

/// Convenience alias matching earlier references.
typedef BurnErrorCode = TransferErrorCode;

/// Role byte carried in BLE INFO and `0x01 HELLO`.
enum BurnRole {
  sender(0x01),
  receiver(0x02);

  const BurnRole(this.code);
  final int code;

  static BurnRole? fromCode(int code) {
    for (final r in values) {
      if (r.code == code) return r;
    }
    return null;
  }
}

/// OS byte carried in BLE INFO.
enum PeerOs {
  ios(0x01, 'ios'),
  android(0x02, 'android'),
  unknown(0x00, 'unknown');

  const PeerOs(this.code, this.dbValue);
  final int code;
  final String dbValue;

  static PeerOs fromCode(int code) {
    for (final o in values) {
      if (o.code == code) return o;
    }
    return PeerOs.unknown;
  }
}

/// Capability bitmask bits (BLE INFO byte 3).
abstract final class CapabilityBits {
  static const int uwb = 1 << 0;
  static const int multipeer = 1 << 1;
  static const int nearbyConnections = 1 << 2;
  static const int hotspot = 1 << 3;
  static const int wifiAware = 1 << 4;

  static bool has(int mask, int bit) => (mask & bit) != 0;
}

/// Wire byte encoding for [DuplicatePolicy] in `0x03 OFFER_ACCEPT`.
extension DuplicatePolicyWire on DuplicatePolicy {
  int get wireByte => this == DuplicatePolicy.replace ? 0x01 : 0x00;

  static DuplicatePolicy? fromWireByte(int byte) {
    if (byte == 0x00) return DuplicatePolicy.keepBoth;
    if (byte == 0x01) return DuplicatePolicy.replace;
    return null;
  }
}

/// `0x06 BURN_COMPLETE` status byte.
enum BurnCompleteStatus {
  ok(0x00),
  hashMismatch(0x01);

  const BurnCompleteStatus(this.code);
  final int code;

  static BurnCompleteStatus? fromCode(int code) {
    for (final s in values) {
      if (s.code == code) return s;
    }
    return null;
  }
}

/// Data-plane transport selected during negotiation, in priority order.
enum DataPlaneKind {
  lanTcp,
  multipeer,
  nearbyConnections,
  wifiAware,
  localHotspot,
}
