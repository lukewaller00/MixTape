/// Compact binary QR Burn Code encoder & decoder (`docs/TRANSFER_PROTOCOL.md` §6).
///
/// Format:
/// ```text
/// BURN1:<base64url_no_padding(payload_bytes)>
/// ```
///
/// `payload_bytes` (Big-Endian):
/// - `[u8 ver = 0x01]`
/// - `[16B session_id]`
/// - `[4B session_nonce]`
/// - `[32B sender_x25519_pubS]`
/// - `[u8 flags]` (`bit 0 = has_hotspot_creds`, `bit 1 = has_lan_endpoint`)
/// - `[u8 host_len][utf8 host]`
/// - `[u16 port]`
/// - `[if flags & 0x01: u8 ssid_len, utf8 ssid, u8 pass_len, utf8 passphrase]`
/// - `[u8 label_len][utf8 device_label]`
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../domain/protocol_constants.dart';
import 'crypto_engine.dart';

/// QR flags bitmask (`docs/TRANSFER_PROTOCOL.md` §6).
abstract final class BurnQrFlags {
  static const int hasHotspotCreds = 1 << 0;
  static const int hasLanEndpoint = 1 << 1;
}

/// Decoded contents of a `BURN1:...` QR code.
@immutable
class BurnQrPayload {
  const BurnQrPayload({
    required this.sessionIdBytes,
    required this.sessionNonce,
    required this.senderPublicKey,
    required this.host,
    required this.port,
    required this.deviceLabel,
    this.hotspotSsid,
    this.hotspotPassphrase,
    this.hasLanEndpoint = true,
    this.protocolVersion = BurnProtocol.version,
  });

  final int protocolVersion;
  final Uint8List sessionIdBytes;
  final Uint8List sessionNonce;
  final Uint8List senderPublicKey;
  final String host;
  final int port;
  final String? hotspotSsid;
  final String? hotspotPassphrase;
  final String deviceLabel;
  final bool hasLanEndpoint;

  bool get hasHotspotCreds =>
      hotspotSsid != null &&
      hotspotSsid!.isNotEmpty &&
      hotspotPassphrase != null;

  String get sessionIdUuid => SessionIdCodec.toUuidString(sessionIdBytes);
  String get sessionNonceHex => SessionIdCodec.bytesToHex(sessionNonce);

  @override
  bool operator ==(Object other) =>
      other is BurnQrPayload &&
      other.protocolVersion == protocolVersion &&
      BurnCryptoEngine.constantTimeEquals(
        other.sessionIdBytes,
        sessionIdBytes,
      ) &&
      BurnCryptoEngine.constantTimeEquals(other.sessionNonce, sessionNonce) &&
      BurnCryptoEngine.constantTimeEquals(
        other.senderPublicKey,
        senderPublicKey,
      ) &&
      other.host == host &&
      other.port == port &&
      other.hotspotSsid == hotspotSsid &&
      other.hotspotPassphrase == hotspotPassphrase &&
      other.deviceLabel == deviceLabel &&
      other.hasLanEndpoint == hasLanEndpoint;

  @override
  int get hashCode => Object.hash(
        protocolVersion,
        sessionIdUuid,
        sessionNonceHex,
        host,
        port,
        hotspotSsid,
        hotspotPassphrase,
        deviceLabel,
        hasLanEndpoint,
      );
}

/// Serializer/parser for `BURN1:` QR Burn Codes.
abstract final class BurnQrCodec {
  static String encode(BurnQrPayload payload) {
    if (payload.protocolVersion != BurnProtocol.version) {
      throw ArgumentError('Unsupported QR version ${payload.protocolVersion}');
    }
    if (payload.sessionIdBytes.length != BurnProtocol.sessionIdBytes) {
      throw ArgumentError('sessionIdBytes must be 16 bytes');
    }
    if (payload.sessionNonce.length != BurnProtocol.sessionNonceBytes) {
      throw ArgumentError('sessionNonce must be 4 bytes');
    }
    if (payload.senderPublicKey.length != BurnProtocol.publicKeyBytes) {
      throw ArgumentError('senderPublicKey must be 32 bytes');
    }
    if (payload.port < 0 || payload.port > 0xFFFF) {
      throw ArgumentError('port out of uint16 range: ${payload.port}');
    }

    final hostBytes = _encodeU8String(payload.host, 'host');
    final labelBytes = _encodeU8String(payload.deviceLabel, 'deviceLabel');

    var flags = 0;
    Uint8List? ssidBytes;
    Uint8List? passBytes;
    if (payload.hasHotspotCreds) {
      flags |= BurnQrFlags.hasHotspotCreds;
      ssidBytes = _encodeU8String(payload.hotspotSsid!, 'hotspotSsid');
      passBytes = _encodeU8String(
        payload.hotspotPassphrase!,
        'hotspotPassphrase',
      );
    }
    if (payload.hasLanEndpoint && payload.host.isNotEmpty) {
      flags |= BurnQrFlags.hasLanEndpoint;
    }

    final builder = BytesBuilder(copy: false)
      ..addByte(payload.protocolVersion)
      ..add(payload.sessionIdBytes)
      ..add(payload.sessionNonce)
      ..add(payload.senderPublicKey)
      ..addByte(flags)
      ..addByte(hostBytes.length)
      ..add(hostBytes);

    final portBytes = Uint8List(2);
    ByteData.sublistView(portBytes).setUint16(0, payload.port, Endian.big);
    builder.add(portBytes);

    if (ssidBytes != null && passBytes != null) {
      builder
        ..addByte(ssidBytes.length)
        ..add(ssidBytes)
        ..addByte(passBytes.length)
        ..add(passBytes);
    }

    builder
      ..addByte(labelBytes.length)
      ..add(labelBytes);

    final raw = builder.takeBytes();
    final encoded = base64Url.encode(raw).replaceAll('=', '');
    return '${BurnProtocol.qrPrefix}$encoded';
  }

  static BurnQrPayload decode(String rawUri) {
    final trimmed = rawUri.trim();
    if (!trimmed.startsWith(BurnProtocol.qrPrefix)) {
      throw const FormatException('QR code must start with "BURN1:"');
    }
    final b64 = trimmed.substring(BurnProtocol.qrPrefix.length);
    if (b64.isEmpty) {
      throw const FormatException('Empty BURN1 payload');
    }
    final Uint8List bytes;
    try {
      bytes = base64Url.decode(base64Url.normalize(b64));
    } on FormatException catch (e) {
      throw FormatException('Invalid base64url in BURN1 QR: ${e.message}');
    }

    // Minimum fixed prefix: 1 + 16 + 4 + 32 + 1 + 1 + 2 + 1 = 58 bytes.
    if (bytes.length < 58) {
      throw FormatException('BURN1 payload too short (${bytes.length} bytes)');
    }

    var cursor = 0;
    final version = bytes[cursor++];
    if (version != BurnProtocol.version) {
      throw FormatException('Unsupported BURN1 version: $version');
    }

    final sessionId = Uint8List.fromList(bytes.sublist(cursor, cursor + 16));
    cursor += 16;
    final sessionNonce = Uint8List.fromList(bytes.sublist(cursor, cursor + 4));
    cursor += 4;
    final senderPub = Uint8List.fromList(bytes.sublist(cursor, cursor + 32));
    cursor += 32;
    final flags = bytes[cursor++];

    String readU8String(String field) {
      if (cursor >= bytes.length) {
        throw FormatException('Truncated BURN1 length for $field');
      }
      final len = bytes[cursor++];
      if (cursor + len > bytes.length) {
        throw FormatException('Truncated BURN1 string for $field');
      }
      final str = utf8.decode(bytes.sublist(cursor, cursor + len));
      cursor += len;
      return str;
    }

    final host = readU8String('host');
    if (cursor + 2 > bytes.length) {
      throw const FormatException('Truncated BURN1 port');
    }
    final port = ByteData.sublistView(bytes, cursor, cursor + 2)
        .getUint16(0, Endian.big);
    cursor += 2;

    String? ssid;
    String? passphrase;
    if ((flags & BurnQrFlags.hasHotspotCreds) != 0) {
      ssid = readU8String('ssid');
      passphrase = readU8String('passphrase');
    }

    final label = readU8String('deviceLabel');

    if (cursor != bytes.length) {
      throw FormatException(
        'Trailing unexpected bytes in BURN1 QR (${bytes.length - cursor} extra)',
      );
    }

    return BurnQrPayload(
      protocolVersion: version,
      sessionIdBytes: sessionId,
      sessionNonce: sessionNonce,
      senderPublicKey: senderPub,
      host: host,
      port: port,
      hotspotSsid: ssid,
      hotspotPassphrase: passphrase,
      deviceLabel: label,
      hasLanEndpoint: (flags & BurnQrFlags.hasLanEndpoint) != 0,
    );
  }

  static Uint8List _encodeU8String(String value, String field) {
    final encoded = Uint8List.fromList(utf8.encode(value));
    if (encoded.length > 255) {
      throw ArgumentError('$field UTF-8 byte length exceeds 255');
    }
    return encoded;
  }
}
