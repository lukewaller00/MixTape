/// Ephemeral X25519 ECDH, transcript-bound HKDF-SHA256 key schedule,
/// directional ChaCha20-Poly1305 AEAD framing cipher, 6-digit SAS, and BLE
/// control fragmentation (`docs/TRANSFER_PROTOCOL.md` §3 & §5).
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart' as c;
import 'package:meta/meta.dart';

import '../domain/protocol_constants.dart';

/// Thrown when AEAD Poly1305 verification or OOB key pinning fails.
class AeadAuthenticationException implements Exception {
  const AeadAuthenticationException(this.message);
  final String message;

  @override
  String toString() => 'AeadAuthenticationException: $message';
}

/// Thrown if a directional 64-bit AEAD frame counter would overflow.
class NonceOverflowException implements Exception {
  const NonceOverflowException();

  @override
  String toString() => 'NonceOverflowException: AEAD frame counter exhausted';
}

/// Derived data-plane session keys & 6-digit Short Authentication String.
@immutable
class DerivedSessionKeys {
  const DerivedSessionKeys({
    required this.clientToServerKey,
    required this.serverToClientKey,
    required this.sasSeed,
    required this.sasCode,
    required this.transcriptHash,
  });

  /// Receiver -> Sender 32-byte ChaCha20-Poly1305 key (`k_c2s`).
  final Uint8List clientToServerKey;

  /// Sender -> Receiver 32-byte ChaCha20-Poly1305 key (`k_s2c`).
  final Uint8List serverToClientKey;

  /// 32-byte SAS seed.
  final Uint8List sasSeed;

  /// Zero-padded 6-digit decimal SAS (`000000`–`999999`).
  final String sasCode;

  /// 32-byte `SHA-256("burndrop/v1" || C_HELLO_66B || S_HELLO_66B)`.
  final Uint8List transcriptHash;

  /// Constructs a directional [SessionAeadCipher] for [localRole].
  SessionAeadCipher createCipherFor(BurnRole localRole) {
    return switch (localRole) {
      BurnRole.receiver => SessionAeadCipher(
          sendKey: clientToServerKey,
          recvKey: serverToClientKey,
        ),
      BurnRole.sender => SessionAeadCipher(
          sendKey: serverToClientKey,
          recvKey: clientToServerKey,
        ),
    };
  }
}

/// Derived BLE control-channel keys + 32-byte `oob_ble_psk` that binds the
/// BLE proximity session into the Wi-Fi data-plane HKDF IKM.
@immutable
class DerivedBleKeys {
  const DerivedBleKeys({
    required this.clientToServerKey,
    required this.serverToClientKey,
    required this.oobBlePsk,
  });

  final Uint8List clientToServerKey;
  final Uint8List serverToClientKey;

  /// 32-byte PSK concatenated to data-plane ECDH (`ikm = ecdh || oob_ble_psk`).
  final Uint8List oobBlePsk;

  SessionAeadCipher createControlCipherFor(BurnRole localRole) {
    return switch (localRole) {
      BurnRole.receiver => SessionAeadCipher(
          sendKey: clientToServerKey,
          recvKey: serverToClientKey,
        ),
      BurnRole.sender => SessionAeadCipher(
          sendKey: serverToClientKey,
          recvKey: clientToServerKey,
        ),
    };
  }
}

/// Stateless cryptographic helper implementing the BurnDrop v1 key schedule.
class BurnCryptoEngine {
  BurnCryptoEngine({Random? secureRandom})
      : _random = secureRandom ?? Random.secure();

  final Random _random;
  static final c.X25519 _x25519 = c.X25519();
  static final c.Hkdf _hkdf96 = c.Hkdf(
    hmac: c.Hmac.sha256(),
    outputLength: 96,
  );

  /// Generates a fresh ephemeral X25519 key pair.
  Future<c.SimpleKeyPair> generateKeyPair() => _x25519.newKeyPair();

  /// Reconstructs an X25519 key pair from a 32-byte seed (useful for tests).
  Future<c.SimpleKeyPair> keyPairFromSeed(Uint8List seed32) {
    if (seed32.length != 32) {
      throw ArgumentError.value(seed32.length, 'seed32', 'must be 32 bytes');
    }
    return _x25519.newKeyPairFromSeed(seed32);
  }

  /// Extracts the 32-byte raw X25519 public key.
  Future<Uint8List> extractPublicKeyBytes(c.SimpleKeyPair keyPair) async {
    final pub = await keyPair.extractPublicKey();
    return Uint8List.fromList(pub.bytes);
  }

  /// Generates [length] cryptographically secure random bytes.
  Uint8List randomBytes(int length) {
    final out = Uint8List(length);
    for (var i = 0; i < length; i++) {
      out[i] = _random.nextInt(256);
    }
    return out;
  }

  /// Constant-time byte comparison to prevent timing side-channels on OOB
  /// public key pinning and digests.
  static bool constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  /// Computes raw 32-byte X25519 shared secret and rejects all-zero low-order
  /// curve points.
  Future<Uint8List> computeSharedSecret({
    required c.SimpleKeyPair localKeyPair,
    required Uint8List remotePublicKey,
  }) async {
    if (remotePublicKey.length != BurnProtocol.publicKeyBytes) {
      throw const AeadAuthenticationException('X25519 public key must be 32 bytes');
    }
    final remote = c.SimplePublicKey(
      remotePublicKey,
      type: c.KeyPairType.x25519,
    );
    final secretKey = await _x25519.sharedSecretKey(
      keyPair: localKeyPair,
      remotePublicKey: remote,
    );
    final secretBytes = Uint8List.fromList(await secretKey.extractBytes());
    // Reject all-zero shared secret (RFC 7748 §6.1 contributory check).
    var acc = 0;
    for (final byte in secretBytes) {
      acc |= byte;
    }
    if (acc == 0) {
      throw const AeadAuthenticationException(
        'Degenerate all-zero X25519 shared secret',
      );
    }
    return secretBytes;
  }

  /// Computes `transcript = SHA-256(utf8("burndrop/v1") || C_HELLO_66B || S_HELLO_66B)`.
  static Uint8List computeTranscriptHash({
    required Uint8List clientHello66,
    required Uint8List serverHello66,
  }) {
    if (clientHello66.length != BurnProtocol.helloPayloadBytes ||
        serverHello66.length != BurnProtocol.helloPayloadBytes) {
      throw ArgumentError(
        'HELLO payloads must be exact ${BurnProtocol.helloPayloadBytes} bytes',
      );
    }
    final prefix = utf8.encode(BurnProtocol.transcriptPrefix);
    final buf = Uint8List(prefix.length + clientHello66.length + serverHello66.length);
    buf.setRange(0, prefix.length, prefix);
    buf.setRange(prefix.length, prefix.length + clientHello66.length, clientHello66);
    buf.setRange(prefix.length + clientHello66.length, buf.length, serverHello66);
    return Uint8List.fromList(crypto.sha256.convert(buf).bytes);
  }

  /// Derives directional data-plane traffic keys (`k_c2s`, `k_s2c`) and
  /// 6-digit SAS from the completed `C_HELLO` / `S_HELLO` exchange
  /// (`docs/TRANSFER_PROTOCOL.md` §5).
  Future<DerivedSessionKeys> deriveDataPlaneKeys({
    required c.SimpleKeyPair localKeyPair,
    required Uint8List remotePublicKey,
    required Uint8List clientHello66,
    required Uint8List serverHello66,
    Uint8List? oobBlePsk,
  }) async {
    if (oobBlePsk != null &&
        oobBlePsk.isNotEmpty &&
        oobBlePsk.length != BurnProtocol.oobBlePskBytes) {
      throw ArgumentError.value(
        oobBlePsk.length,
        'oobBlePsk',
        'must be 0 or ${BurnProtocol.oobBlePskBytes} bytes',
      );
    }

    final ecdh = await computeSharedSecret(
      localKeyPair: localKeyPair,
      remotePublicKey: remotePublicKey,
    );
    final transcript = computeTranscriptHash(
      clientHello66: clientHello66,
      serverHello66: serverHello66,
    );

    final ikmBytes = (oobBlePsk == null || oobBlePsk.isEmpty)
        ? ecdh
        : Uint8List.fromList([...ecdh, ...oobBlePsk]);

    final okmKey = await _hkdf96.deriveKey(
      secretKey: c.SecretKey(ikmBytes),
      nonce: transcript,
      info: utf8.encode(BurnProtocol.hkdfKeysInfo),
    );
    final okm = Uint8List.fromList(await okmKey.extractBytes());
    final kC2s = Uint8List.fromList(okm.sublist(0, 32));
    final kS2c = Uint8List.fromList(okm.sublist(32, 64));
    final sasSeed = Uint8List.fromList(okm.sublist(64, 96));

    final sasInt = ByteData.sublistView(sasSeed, 0, 4).getUint32(0, Endian.big);
    final sasCode = (sasInt % 1000000).toString().padLeft(6, '0');

    return DerivedSessionKeys(
      clientToServerKey: kC2s,
      serverToClientKey: kS2c,
      sasSeed: sasSeed,
      sasCode: sasCode,
      transcriptHash: transcript,
    );
  }

  /// Derives directional BLE `CONTROL` keys plus the 32-byte `oob_ble_psk`
  /// bound into the subsequent Wi-Fi data-plane handshake.
  Future<DerivedBleKeys> deriveBleKeys({
    required c.SimpleKeyPair localKeyPair,
    required Uint8List remotePublicKey,
    required Uint8List sessionIdBytes,
    required Uint8List senderPublicKey,
    required Uint8List receiverPublicKey,
  }) async {
    if (sessionIdBytes.length != BurnProtocol.sessionIdBytes) {
      throw ArgumentError('sessionIdBytes must be 16 bytes');
    }
    final ecdh = await computeSharedSecret(
      localKeyPair: localKeyPair,
      remotePublicKey: remotePublicKey,
    );
    final saltInput = Uint8List.fromList([
      ...utf8.encode(BurnProtocol.bleTranscriptPrefix),
      ...sessionIdBytes,
      ...senderPublicKey,
      ...receiverPublicKey,
    ]);
    final salt = Uint8List.fromList(crypto.sha256.convert(saltInput).bytes);
    final okmKey = await _hkdf96.deriveKey(
      secretKey: c.SecretKey(ecdh),
      nonce: salt,
      info: utf8.encode(BurnProtocol.hkdfBleControlInfo),
    );
    final okm = Uint8List.fromList(await okmKey.extractBytes());
    return DerivedBleKeys(
      clientToServerKey: Uint8List.fromList(okm.sublist(0, 32)),
      serverToClientKey: Uint8List.fromList(okm.sublist(32, 64)),
      oobBlePsk: Uint8List.fromList(okm.sublist(64, 96)),
    );
  }
}

/// Stateful per-connection directional ChaCha20-Poly1305 AEAD cipher.
///
/// - Nonce = `[4x 0x00][u64 BE counter]`, independently starting at `0` per
///   direction and incremented by `1` per frame.
/// - AAD = `[u8 msgType.code]`.
/// - Wire format = `ciphertext || 16-byte Poly1305 MAC`.
class SessionAeadCipher {
  SessionAeadCipher({
    required Uint8List sendKey,
    required Uint8List recvKey,
    int initialSendCounter = 0,
    int initialRecvCounter = 0,
  })  : _sendKey = c.SecretKey(Uint8List.fromList(sendKey)),
        _recvKey = c.SecretKey(Uint8List.fromList(recvKey)),
        _sendCounter = initialSendCounter,
        _recvCounter = initialRecvCounter {
    if (sendKey.length != BurnProtocol.aeadKeyBytes ||
        recvKey.length != BurnProtocol.aeadKeyBytes) {
      throw ArgumentError('AEAD keys must be 32 bytes');
    }
    if (initialSendCounter < 0 || initialRecvCounter < 0) {
      throw ArgumentError('Initial counters must be non-negative');
    }
  }

  /// Maximum allowed signed-64-bit-safe counter value (strictly before wrap).
  static const int maxCounter = 0x7FFFFFFFFFFFFFFE;

  static final c.Chacha20 _chacha = c.Chacha20.poly1305Aead();

  final c.SecretKey _sendKey;
  final c.SecretKey _recvKey;
  int _sendCounter;
  int _recvCounter;

  int get sendCounter => _sendCounter;
  int get recvCounter => _recvCounter;

  /// Builds the 12-byte nonce `[0,0,0,0, u64 BE counter]`.
  static Uint8List buildNonce(int counter) {
    if (counter < 0 || counter > maxCounter) {
      throw const NonceOverflowException();
    }
    final nonce = Uint8List(BurnProtocol.aeadNonceBytes);
    final bd = ByteData.sublistView(nonce);
    // Bytes 0..3 stay 0x00.
    bd.setUint64(4, counter, Endian.big);
    return nonce;
  }

  /// Encrypts [plaintext] with AAD = `[type.code]` and returns `ciphertext || tag`.
  Future<Uint8List> encrypt(MessageType type, Uint8List plaintext) async {
    return encryptWithAad(Uint8List.fromList([type.code]), plaintext);
  }

  /// Encrypts [plaintext] with explicit [aad] and returns `ciphertext || tag`.
  Future<Uint8List> encryptWithAad(Uint8List aad, Uint8List plaintext) async {
    if (_sendCounter > maxCounter) {
      throw const NonceOverflowException();
    }
    final nonce = buildNonce(_sendCounter);
    _sendCounter++;

    final box = await _chacha.encrypt(
      plaintext,
      secretKey: _sendKey,
      nonce: nonce,
      aad: aad,
    );
    final out = Uint8List(box.cipherText.length + BurnProtocol.aeadTagBytes);
    out.setRange(0, box.cipherText.length, box.cipherText);
    out.setRange(box.cipherText.length, out.length, box.mac.bytes);
    return out;
  }

  /// Decrypts `ciphertext || tag` with AAD = `[type.code]`.
  /// Throws [AeadAuthenticationException] on any authentication or length error.
  Future<Uint8List> decrypt(
    MessageType type,
    Uint8List ciphertextAndTag,
  ) async {
    return decryptWithAad(Uint8List.fromList([type.code]), ciphertextAndTag);
  }

  /// Decrypts `ciphertext || tag` with explicit [aad].
  Future<Uint8List> decryptWithAad(
    Uint8List aad,
    Uint8List ciphertextAndTag,
  ) async {
    if (_recvCounter > maxCounter) {
      throw const NonceOverflowException();
    }
    if (ciphertextAndTag.length < BurnProtocol.aeadTagBytes) {
      throw const AeadAuthenticationException(
        'AEAD frame shorter than 16-byte Poly1305 tag',
      );
    }
    final nonce = buildNonce(_recvCounter);
    _recvCounter++;

    final cipherLen = ciphertextAndTag.length - BurnProtocol.aeadTagBytes;
    final cipherText = Uint8List.sublistView(ciphertextAndTag, 0, cipherLen);
    final tagBytes = Uint8List.sublistView(ciphertextAndTag, cipherLen);

    final box = c.SecretBox(
      cipherText,
      nonce: nonce,
      mac: c.Mac(tagBytes),
    );
    try {
      final clear = await _chacha.decrypt(
        box,
        secretKey: _recvKey,
        aad: aad,
      );
      return Uint8List.fromList(clear);
    } on c.SecretBoxAuthenticationError {
      throw const AeadAuthenticationException('Poly1305 MAC verification failed');
    }
  }
}

/// Conversions between UUID strings (`xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx`),
/// 32-char lowercase hex strings (`sid=` in mDNS TXT), and raw 16-byte arrays.
abstract final class SessionIdCodec {
  static final Uint8List zeroBytes = Uint8List(BurnProtocol.sessionIdBytes);

  static bool isAllZero(Uint8List bytes) {
    if (bytes.length != BurnProtocol.sessionIdBytes) return false;
    for (final b in bytes) {
      if (b != 0) return false;
    }
    return true;
  }

  /// Accepts either canonical dashed UUID or 32-char hex string.
  static Uint8List parseToBytes(String sessionId) {
    final hex = sessionId.replaceAll('-', '').trim().toLowerCase();
    if (hex.length != 32 || !RegExp(r'^[0-9a-f]{32}$').hasMatch(hex)) {
      throw FormatException('Invalid session_id: "$sessionId"');
    }
    final out = Uint8List(16);
    for (var i = 0; i < 16; i++) {
      out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }

  /// Formats 16 raw bytes as canonical lowercase dashed UUID v4 string.
  static String toUuidString(Uint8List bytes) {
    final hex = toHex32(bytes);
    return '${hex.substring(0, 8)}-'
        '${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-'
        '${hex.substring(16, 20)}-'
        '${hex.substring(20, 32)}';
  }

  /// Formats 16 raw bytes as 32-char lowercase hex (for mDNS `sid=` TXT).
  static String toHex32(Uint8List bytes) {
    if (bytes.length != BurnProtocol.sessionIdBytes) {
      throw ArgumentError('session_id must be 16 bytes');
    }
    return bytesToHex(bytes);
  }

  static String bytesToHex(List<int> bytes) {
    final sb = StringBuffer();
    for (final b in bytes) {
      sb.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return sb.toString();
  }

  static Uint8List hexToBytes(String hex) {
    final clean = hex.trim().toLowerCase();
    if (clean.length.isOdd || !RegExp(r'^[0-9a-f]*$').hasMatch(clean)) {
      throw FormatException('Invalid hex string: "$hex"');
    }
    final out = Uint8List(clean.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      out[i] = int.parse(clean.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }
}

/// Reference BLE 2-byte fragmentation / reassembly codec matching
/// `docs/TRANSFER_PROTOCOL.md` §3 (`[u8 flags][u8 frag_seq][chunk]`, max 4096B).
class BleFragmentCodec {
  /// Splits [payload] into MTU-safe fragments (`attPayloadSize >= 20`).
  static List<Uint8List> fragment(
    Uint8List payload, {
    int attPayloadSize = BurnProtocol.bleMinPayloadMtu,
  }) {
    if (payload.length > BurnProtocol.bleMaxReassembledBytes) {
      throw ArgumentError(
        'BLE payload ${payload.length} exceeds ${BurnProtocol.bleMaxReassembledBytes}B cap',
      );
    }
    final maxChunk = attPayloadSize - BurnProtocol.bleFragHeaderBytes;
    if (maxChunk < 1) {
      throw ArgumentError('attPayloadSize must be >= 3');
    }
    if (payload.isEmpty) {
      return [
        Uint8List.fromList([
          BurnProtocol.bleFragFlagStart | BurnProtocol.bleFragFlagEnd,
          0,
        ]),
      ];
    }
    final fragments = <Uint8List>[];
    var seq = 0;
    var offset = 0;
    while (offset < payload.length) {
      final end = (offset + maxChunk).clamp(0, payload.length);
      var flags = 0;
      if (offset == 0) flags |= BurnProtocol.bleFragFlagStart;
      if (end == payload.length) flags |= BurnProtocol.bleFragFlagEnd;
      final frag = Uint8List(BurnProtocol.bleFragHeaderBytes + (end - offset));
      frag[0] = flags;
      frag[1] = seq & 0xFF;
      frag.setRange(2, frag.length, payload, offset);
      fragments.add(frag);
      offset = end;
      seq++;
    }
    return fragments;
  }
}

/// Stateful reassembler for incoming BLE GATT fragments.
class BleFragmentReassembler {
  final BytesBuilder _builder = BytesBuilder(copy: false);
  bool _inProgress = false;
  int _expectedSeq = 0;

  /// Feeds one raw GATT fragment. Returns the completed message when `END` is
  /// seen, or `null` while awaiting remaining fragments. Throws [FormatException]
  /// on sequence/cap violations and resets internal state.
  Uint8List? addFragment(Uint8List fragment) {
    if (fragment.length < BurnProtocol.bleFragHeaderBytes) {
      reset();
      throw const FormatException('BLE fragment shorter than 2-byte header');
    }
    final flags = fragment[0];
    final seq = fragment[1];
    final isStart = (flags & BurnProtocol.bleFragFlagStart) != 0;
    final isEnd = (flags & BurnProtocol.bleFragFlagEnd) != 0;

    if (isStart) {
      _builder.clear();
      _inProgress = true;
      _expectedSeq = seq;
    } else if (!_inProgress) {
      throw const FormatException('BLE continuation fragment without START');
    }

    if (seq != (_expectedSeq & 0xFF)) {
      reset();
      throw FormatException(
        'BLE fragment sequence mismatch: expected ${_expectedSeq & 0xFF}, got $seq',
      );
    }
    _expectedSeq = (_expectedSeq + 1) & 0xFF;

    final chunkLen = fragment.length - BurnProtocol.bleFragHeaderBytes;
    if (_builder.length + chunkLen > BurnProtocol.bleMaxReassembledBytes) {
      reset();
      throw const FormatException('BLE reassembled message exceeds 4096B cap');
    }
    if (chunkLen > 0) {
      _builder.add(Uint8List.sublistView(fragment, 2));
    }

    if (isEnd) {
      final result = _builder.takeBytes();
      _inProgress = false;
      _expectedSeq = 0;
      return result;
    }
    return null;
  }

  void reset() {
    _builder.clear();
    _inProgress = false;
    _expectedSeq = 0;
  }
}
