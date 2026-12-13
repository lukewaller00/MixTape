/// Length-prefixed big-endian binary wire codec & encrypted frame channel
/// (`docs/TRANSFER_PROTOCOL.md` §5).
///
/// Outer frame: `[4B uint32 BE length][1B msg_type][payload (length - 1 bytes)]`
/// where `1 <= length <= 16 MiB`.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../domain/protocol_constants.dart';
import '../domain/transfer_models.dart';
import 'crypto_engine.dart';
import 'data_plane_transport.dart';

/// Wire-level protocol violation or peer-reported error.
class WireProtocolException implements Exception {
  const WireProtocolException(this.code, this.message);

  final TransferErrorCode code;
  final String message;

  @override
  String toString() => 'WireProtocolException(${code.wireName}): $message';
}

/// Thrown when reading a frame exceeds the requested timeout.
class WireTimeoutException implements Exception {
  const WireTimeoutException(this.message);
  final String message;

  @override
  String toString() => 'WireTimeoutException: $message';
}

/// Thrown when the transport closes cleanly or unexpectedly mid-frame.
class WireDisconnectedException implements Exception {
  const WireDisconnectedException(this.message, {this.cause});
  final String message;
  final Object? cause;

  @override
  String toString() => 'WireDisconnectedException: $message';
}

/// A decoded outer frame (`type` + decrypted payload bytes).
@immutable
class RawFrame {
  const RawFrame(this.type, this.payload);

  final MessageType type;
  final Uint8List payload;
}

// ---------------------------------------------------------------------------
// Message payloads (exact big-endian binary layouts per TRANSFER_PROTOCOL §5)
// ---------------------------------------------------------------------------

/// `0x01 HELLO` (exact 66 bytes, plaintext):
/// `[u8 ver=1][u8 role][16B session_id][32B x25519_pub][16B conn_nonce]`
@immutable
class HelloMessage {
  const HelloMessage({
    required this.protocolVersion,
    required this.role,
    required this.sessionIdBytes,
    required this.publicKey,
    required this.connectionNonce,
  });

  final int protocolVersion;
  final BurnRole role;
  final Uint8List sessionIdBytes;
  final Uint8List publicKey;
  final Uint8List connectionNonce;

  Uint8List encode() {
    if (sessionIdBytes.length != BurnProtocol.sessionIdBytes) {
      throw ArgumentError('sessionIdBytes must be 16 bytes');
    }
    if (publicKey.length != BurnProtocol.publicKeyBytes) {
      throw ArgumentError('publicKey must be 32 bytes');
    }
    if (connectionNonce.length != BurnProtocol.connectionNonceBytes) {
      throw ArgumentError('connectionNonce must be 16 bytes');
    }
    final out = Uint8List(BurnProtocol.helloPayloadBytes);
    out[0] = protocolVersion & 0xFF;
    out[1] = role.code;
    out.setRange(2, 18, sessionIdBytes);
    out.setRange(18, 50, publicKey);
    out.setRange(50, 66, connectionNonce);
    return out;
  }

  factory HelloMessage.decode(Uint8List payload) {
    if (payload.length != BurnProtocol.helloPayloadBytes) {
      throw WireProtocolException(
        TransferErrorCode.protocolViolation,
        'HELLO must be exact ${BurnProtocol.helloPayloadBytes}B, got ${payload.length}B',
      );
    }
    final ver = payload[0];
    if (ver != BurnProtocol.version) {
      throw WireProtocolException(
        TransferErrorCode.versionMismatch,
        'Unsupported protocol version: $ver',
      );
    }
    final role = BurnRole.fromCode(payload[1]);
    if (role == null) {
      throw WireProtocolException(
        TransferErrorCode.protocolViolation,
        'Invalid HELLO role byte: ${payload[1]}',
      );
    }
    return HelloMessage(
      protocolVersion: ver,
      role: role,
      sessionIdBytes: Uint8List.fromList(payload.sublist(2, 18)),
      publicKey: Uint8List.fromList(payload.sublist(18, 50)),
      connectionNonce: Uint8List.fromList(payload.sublist(50, 66)),
    );
  }
}

/// `0x02 ALBUM_OFFER`:
/// `[u32 BE json_len][utf8 json manifest][u32 BE cover_len][cover_bytes]`
abstract final class AlbumOfferCodec {
  static Uint8List encode(AlbumOffer offer) {
    final jsonBytes = offer.manifest.toJsonBytes();
    if (jsonBytes.length > BurnProtocol.maxManifestJsonBytes) {
      throw const WireProtocolException(
        TransferErrorCode.protocolViolation,
        'ALBUM_OFFER manifest exceeds 2 MiB cap',
      );
    }
    final cover = offer.coverBytes;
    final coverLen = cover?.length ?? 0;
    if (coverLen > BurnProtocol.maxCoverBytes) {
      throw const WireProtocolException(
        TransferErrorCode.protocolViolation,
        'ALBUM_OFFER cover exceeds 5 MiB cap',
      );
    }
    final out = Uint8List(4 + jsonBytes.length + 4 + coverLen);
    final bd = ByteData.sublistView(out);
    bd.setUint32(0, jsonBytes.length, Endian.big);
    out.setRange(4, 4 + jsonBytes.length, jsonBytes);
    final coverLenOffset = 4 + jsonBytes.length;
    bd.setUint32(coverLenOffset, coverLen, Endian.big);
    if (cover != null && coverLen > 0) {
      out.setRange(coverLenOffset + 4, out.length, cover);
    }
    return out;
  }

  static AlbumOffer decode(Uint8List payload) {
    if (payload.length < 8) {
      throw const WireProtocolException(
        TransferErrorCode.protocolViolation,
        'ALBUM_OFFER truncated header',
      );
    }
    final bd = ByteData.sublistView(payload);
    final jsonLen = bd.getUint32(0, Endian.big);
    if (jsonLen > BurnProtocol.maxManifestJsonBytes) {
      throw WireProtocolException(
        TransferErrorCode.protocolViolation,
        'ALBUM_OFFER json_len $jsonLen exceeds 2 MiB cap',
      );
    }
    if (4 + jsonLen + 4 > payload.length) {
      throw const WireProtocolException(
        TransferErrorCode.protocolViolation,
        'ALBUM_OFFER truncated manifest JSON',
      );
    }
    final coverLenOffset = 4 + jsonLen;
    final coverLen = bd.getUint32(coverLenOffset, Endian.big);
    if (coverLen > BurnProtocol.maxCoverBytes) {
      throw WireProtocolException(
        TransferErrorCode.protocolViolation,
        'ALBUM_OFFER cover_len $coverLen exceeds 5 MiB cap',
      );
    }
    final expectedTotal = coverLenOffset + 4 + coverLen;
    if (payload.length != expectedTotal) {
      throw WireProtocolException(
        TransferErrorCode.protocolViolation,
        'ALBUM_OFFER payload length mismatch (expected $expectedTotal, got ${payload.length})',
      );
    }
    final jsonSlice = Uint8List.sublistView(payload, 4, 4 + jsonLen);
    final AlbumOfferManifest manifest;
    try {
      manifest = AlbumOfferManifest.fromJsonBytes(jsonSlice);
    } on ManifestValidationException catch (e) {
      throw WireProtocolException(e.errorCode, e.message);
    }
    final coverBytes = coverLen > 0
        ? Uint8List.fromList(payload.sublist(coverLenOffset + 4, expectedTotal))
        : null;
    return AlbumOffer(manifest: manifest, coverBytes: coverBytes);
  }
}

/// `0x03 OFFER_ACCEPT` (exact 12 bytes):
/// `[u8 accepted (0|1)][u8 policy (0|1)][u16 BE resume_file_index][u64 BE resume_byte_offset]`
abstract final class OfferAcceptCodec {
  static Uint8List encode(OfferAccept msg) {
    if (msg.resumeFileIndex < 0 || msg.resumeFileIndex > 0xFFFF) {
      throw ArgumentError('resumeFileIndex out of uint16 range');
    }
    if (msg.resumeByteOffset < 0) {
      throw ArgumentError('resumeByteOffset must be non-negative');
    }
    final out = Uint8List(BurnProtocol.offerAcceptPayloadBytes);
    final bd = ByteData.sublistView(out);
    out[0] = msg.accepted ? 0x01 : 0x00;
    out[1] = msg.duplicatePolicy.wireByte;
    bd.setUint16(2, msg.resumeFileIndex, Endian.big);
    bd.setUint64(4, msg.resumeByteOffset, Endian.big);
    return out;
  }

  static OfferAccept decode(Uint8List payload) {
    if (payload.length != BurnProtocol.offerAcceptPayloadBytes) {
      throw WireProtocolException(
        TransferErrorCode.protocolViolation,
        'OFFER_ACCEPT must be exact ${BurnProtocol.offerAcceptPayloadBytes}B, got ${payload.length}B',
      );
    }
    final accByte = payload[0];
    if (accByte != 0x00 && accByte != 0x01) {
      throw WireProtocolException(
        TransferErrorCode.protocolViolation,
        'Invalid OFFER_ACCEPT accepted byte: $accByte',
      );
    }
    final policy = DuplicatePolicyWire.fromWireByte(payload[1]);
    if (policy == null) {
      throw WireProtocolException(
        TransferErrorCode.protocolViolation,
        'Invalid OFFER_ACCEPT policy byte: ${payload[1]}',
      );
    }
    final bd = ByteData.sublistView(payload);
    final fileIndex = bd.getUint16(2, Endian.big);
    final byteOffset = bd.getUint64(4, Endian.big);
    if (byteOffset < 0) {
      throw const WireProtocolException(
        TransferErrorCode.protocolViolation,
        'OFFER_ACCEPT negative resume_byte_offset',
      );
    }
    return OfferAccept(
      accepted: accByte == 0x01,
      duplicatePolicy: policy,
      resumeFileIndex: fileIndex,
      resumeByteOffset: byteOffset,
    );
  }
}

/// `0x04 FILE_CHUNK`:
/// `[u16 BE file_index][u64 BE byte_offset][u32 BE chunk_len][raw_bytes]`
@immutable
class FileChunkMessage {
  const FileChunkMessage({
    required this.fileIndex,
    required this.byteOffset,
    required this.bytes,
  });

  final int fileIndex;
  final int byteOffset;
  final Uint8List bytes;

  Uint8List encode() {
    if (fileIndex < 0 || fileIndex > 0xFFFF) {
      throw ArgumentError('fileIndex out of uint16 range');
    }
    if (byteOffset < 0) {
      throw ArgumentError('byteOffset must be non-negative');
    }
    if (bytes.length > BurnProtocol.maxChunkSize) {
      throw ArgumentError(
        'FILE_CHUNK length ${bytes.length} exceeds ${BurnProtocol.maxChunkSize}',
      );
    }
    final out = Uint8List(BurnProtocol.fileChunkHeaderBytes + bytes.length);
    final bd = ByteData.sublistView(out);
    bd.setUint16(0, fileIndex, Endian.big);
    bd.setUint64(2, byteOffset, Endian.big);
    bd.setUint32(10, bytes.length, Endian.big);
    out.setRange(BurnProtocol.fileChunkHeaderBytes, out.length, bytes);
    return out;
  }

  factory FileChunkMessage.decode(Uint8List payload) {
    if (payload.length < BurnProtocol.fileChunkHeaderBytes) {
      throw const WireProtocolException(
        TransferErrorCode.protocolViolation,
        'FILE_CHUNK truncated header',
      );
    }
    final bd = ByteData.sublistView(payload);
    final fileIndex = bd.getUint16(0, Endian.big);
    final byteOffset = bd.getUint64(2, Endian.big);
    final chunkLen = bd.getUint32(10, Endian.big);
    if (byteOffset < 0) {
      throw const WireProtocolException(
        TransferErrorCode.protocolViolation,
        'FILE_CHUNK negative byte_offset',
      );
    }
    if (chunkLen > BurnProtocol.maxChunkSize) {
      throw WireProtocolException(
        TransferErrorCode.protocolViolation,
        'FILE_CHUNK len $chunkLen exceeds 1 MiB cap',
      );
    }
    final expectedTotal = BurnProtocol.fileChunkHeaderBytes + chunkLen;
    if (payload.length != expectedTotal) {
      throw WireProtocolException(
        TransferErrorCode.protocolViolation,
        'FILE_CHUNK payload length mismatch (expected $expectedTotal, got ${payload.length})',
      );
    }
    return FileChunkMessage(
      fileIndex: fileIndex,
      byteOffset: byteOffset,
      bytes: Uint8List.sublistView(payload, BurnProtocol.fileChunkHeaderBytes),
    );
  }
}

/// `0x05 FILE_ACK` (exact 10 bytes):
/// `[u16 BE file_index][u64 BE committed_offset]`
@immutable
class FileAckMessage {
  const FileAckMessage({
    required this.fileIndex,
    required this.committedOffset,
  });

  final int fileIndex;
  final int committedOffset;

  Uint8List encode() {
    final out = Uint8List(BurnProtocol.fileAckPayloadBytes);
    final bd = ByteData.sublistView(out);
    bd.setUint16(0, fileIndex, Endian.big);
    bd.setUint64(2, committedOffset, Endian.big);
    return out;
  }

  factory FileAckMessage.decode(Uint8List payload) {
    if (payload.length != BurnProtocol.fileAckPayloadBytes) {
      throw WireProtocolException(
        TransferErrorCode.protocolViolation,
        'FILE_ACK must be exact ${BurnProtocol.fileAckPayloadBytes}B, got ${payload.length}B',
      );
    }
    final bd = ByteData.sublistView(payload);
    final fileIndex = bd.getUint16(0, Endian.big);
    final committedOffset = bd.getUint64(2, Endian.big);
    if (committedOffset < 0) {
      throw const WireProtocolException(
        TransferErrorCode.protocolViolation,
        'FILE_ACK negative committed_offset',
      );
    }
    return FileAckMessage(
      fileIndex: fileIndex,
      committedOffset: committedOffset,
    );
  }
}

/// `0x06 BURN_COMPLETE`:
/// `[u8 status (0=ok, 1=hash_mismatch)][utf8 summary]`
@immutable
class BurnCompleteMessage {
  const BurnCompleteMessage({required this.status, this.summary = ''});

  final BurnCompleteStatus status;
  final String summary;

  bool get isOk => status == BurnCompleteStatus.ok;

  Uint8List encode() {
    final msgBytes = utf8.encode(summary);
    final out = Uint8List(1 + msgBytes.length);
    out[0] = status.code;
    out.setRange(1, out.length, msgBytes);
    return out;
  }

  factory BurnCompleteMessage.decode(Uint8List payload) {
    if (payload.isEmpty) {
      throw const WireProtocolException(
        TransferErrorCode.protocolViolation,
        'BURN_COMPLETE empty payload',
      );
    }
    final status = BurnCompleteStatus.fromCode(payload[0]);
    if (status == null) {
      throw WireProtocolException(
        TransferErrorCode.protocolViolation,
        'Invalid BURN_COMPLETE status byte: ${payload[0]}',
      );
    }
    final summary = payload.length > 1
        ? utf8.decode(payload.sublist(1), allowMalformed: true)
        : '';
    return BurnCompleteMessage(status: status, summary: summary);
  }
}

/// `0xFF ERROR`:
/// `[u8 error_code][utf8 message]`
@immutable
class ErrorMessage {
  const ErrorMessage(this.code, this.message);

  final TransferErrorCode code;
  final String message;

  Uint8List encode() {
    final msgBytes = utf8.encode(message);
    final out = Uint8List(1 + msgBytes.length);
    out[0] = code.code;
    out.setRange(1, out.length, msgBytes);
    return out;
  }

  factory ErrorMessage.decode(Uint8List payload) {
    if (payload.isEmpty) {
      throw const WireProtocolException(
        TransferErrorCode.protocolViolation,
        'ERROR frame missing error_code byte',
      );
    }
    final code = TransferErrorCode.fromCode(payload[0]);
    final msg = payload.length > 1
        ? utf8.decode(payload.sublist(1), allowMalformed: true)
        : code.wireName;
    return ErrorMessage(code, msg);
  }
}

// ---------------------------------------------------------------------------
// Framed & optionally AEAD-encrypted duplex channel over any DataPlaneTransport
// ---------------------------------------------------------------------------

/// Reads and writes length-prefixed frames over a [DataPlaneTransport],
/// seamlessly upgrading from plaintext (`HELLO` / pre-handshake `ERROR`) to
/// ChaCha20-Poly1305 AEAD once both `HELLO` frames succeed.
class FrameChannel {
  FrameChannel(this._transport) {
    _sub = _transport.incoming.listen(
      _onData,
      onError: _onError,
      onDone: _onDone,
      cancelOnError: false,
    );
  }

  final DataPlaneTransport _transport;
  StreamSubscription<Uint8List>? _sub;
  SessionAeadCipher? _cipher;

  // Streaming byte accumulator queue.
  final Queue<Uint8List> _chunks = Queue<Uint8List>();
  int _headOffset = 0;
  int _bufferedBytes = 0;
  bool _eof = false;
  Object? _streamError;
  Completer<void>? _dataAvailable;

  // Serializes outbound writes so frames never interleave on the wire.
  Future<void> _writeTail = Future<void>.value();
  bool _closed = false;

  bool get isEncrypted => _cipher != null;
  bool get isClosed => _closed;

  /// Enables directional ChaCha20-Poly1305 AEAD encryption for all subsequent
  /// outbound and inbound frames.
  void enableEncryption(SessionAeadCipher cipher) {
    if (_cipher != null) {
      throw StateError('FrameChannel encryption already enabled');
    }
    _cipher = cipher;
  }

  /// Sends one frame (plaintext before [enableEncryption], AEAD-encrypted after).
  Future<void> sendFrame(
    MessageType type,
    Uint8List payload, {
    bool flush = false,
  }) {
    final op = _writeTail.then((_) async {
      if (_closed) {
        throw const WireDisconnectedException('FrameChannel is closed');
      }
      final wirePayload =
          _cipher == null ? payload : await _cipher!.encrypt(type, payload);
      final frameLen = 1 + wirePayload.length;
      if (frameLen < 1 || frameLen > BurnProtocol.maxFrameLength) {
        throw WireProtocolException(
          TransferErrorCode.protocolViolation,
          'Outbound frame length $frameLen out of bounds',
        );
      }
      final packet = Uint8List(BurnProtocol.lengthPrefixBytes + frameLen);
      ByteData.sublistView(packet, 0, 4).setUint32(0, frameLen, Endian.big);
      packet[4] = type.code;
      packet.setRange(5, packet.length, wirePayload);
      await _transport.write(packet);
      if (flush) {
        await _transport.flush();
      }
    });
    _writeTail = op.catchError((_) {});
    return op;
  }

  /// Best-effort sends an `0xFF ERROR` frame (plaintext pre-HELLO, AEAD
  /// post-HELLO) and ignores transport errors.
  Future<void> trySendError(TransferErrorCode code, String message) async {
    try {
      await sendFrame(
        MessageType.error,
        ErrorMessage(code, message).encode(),
        flush: true,
      );
    } catch (_) {}
  }

  /// Reads the next complete frame (decrypting if encryption is active).
  ///
  /// On ANY AEAD authentication failure, closes the underlying transport
  /// immediately without replying and rethrows [AeadAuthenticationException].
  Future<RawFrame> readFrame({Duration? timeout}) async {
    final readFuture = _readFrameInternal();
    if (timeout == null) return readFuture;
    return readFuture.timeout(
      timeout,
      onTimeout: () => throw WireTimeoutException(
        'Timed out waiting for frame after ${timeout.inSeconds}s',
      ),
    );
  }

  Future<RawFrame> _readFrameInternal() async {
    final lenBytes = await _readExact(BurnProtocol.lengthPrefixBytes);
    final frameLen = ByteData.sublistView(lenBytes).getUint32(0, Endian.big);
    if (frameLen < 1 || frameLen > BurnProtocol.maxFrameLength) {
      throw WireProtocolException(
        TransferErrorCode.protocolViolation,
        'Frame length $frameLen outside [1, ${BurnProtocol.maxFrameLength}]',
      );
    }
    final body = await _readExact(frameLen);
    final type = MessageType.fromCode(body[0]);
    if (type == null) {
      throw WireProtocolException(
        TransferErrorCode.protocolViolation,
        'Unknown wire message type: 0x${body[0].toRadixString(16)}',
      );
    }
    final rawPayload = Uint8List.sublistView(body, 1);

    if (_cipher == null) {
      return RawFrame(type, Uint8List.fromList(rawPayload));
    }

    try {
      final clear = await _cipher!.decrypt(type, rawPayload);
      return RawFrame(type, clear);
    } on AeadAuthenticationException {
      // Immediately terminate without replying per TRANSFER_PROTOCOL §5.
      await close();
      rethrow;
    } on NonceOverflowException {
      await close();
      throw const AeadAuthenticationException('AEAD counter overflow');
    }
  }

  Future<Uint8List> _readExact(int count) async {
    while (_bufferedBytes < count) {
      if (_streamError != null) {
        throw WireDisconnectedException(
          'Transport read error: $_streamError',
          cause: _streamError,
        );
      }
      if (_eof) {
        throw const WireDisconnectedException('Peer closed connection');
      }
      _dataAvailable ??= Completer<void>();
      await _dataAvailable!.future;
    }

    final out = Uint8List(count);
    var written = 0;
    while (written < count) {
      final head = _chunks.first;
      final available = head.length - _headOffset;
      final take = (count - written) < available ? (count - written) : available;
      out.setRange(written, written + take, head, _headOffset);
      written += take;
      _headOffset += take;
      _bufferedBytes -= take;
      if (_headOffset == head.length) {
        _chunks.removeFirst();
        _headOffset = 0;
      }
    }
    return out;
  }

  void _onData(Uint8List chunk) {
    if (chunk.isEmpty) return;
    _chunks.addLast(chunk);
    _bufferedBytes += chunk.length;
    _notifyWaiter();
  }

  void _onError(Object error, StackTrace _) {
    _streamError ??= error;
    _notifyWaiter();
  }

  void _onDone() {
    _eof = true;
    _notifyWaiter();
  }

  void _notifyWaiter() {
    final waiter = _dataAvailable;
    if (waiter != null && !waiter.isCompleted) {
      _dataAvailable = null;
      waiter.complete();
    }
  }

  Future<void> flush() async {
    await _writeTail;
    if (!_closed) {
      await _transport.flush();
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _eof = true;
    _notifyWaiter();
    try {
      await _sub?.cancel();
    } catch (_) {}
    try {
      await _transport.close();
    } catch (_) {}
  }
}
