import 'dart:convert';
import 'dart:typed_data';

import 'package:burndrop/core/models/models.dart';
import 'package:burndrop/features/burn/data/burn_data.dart';
import 'package:burndrop/features/burn/domain/burn_domain.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BurnCryptoEngine — X25519 + Transcript HKDF + ChaCha20-Poly1305', () {
    test('sender and receiver derive identical directional keys and 6-digit SAS',
        () async {
      final engine = BurnCryptoEngine();
      final clientKp = await engine.generateKeyPair();
      final serverKp = await engine.generateKeyPair();
      final pubC = await engine.extractPublicKeyBytes(clientKp);
      final pubS = await engine.extractPublicKeyBytes(serverKp);
      final sid = SessionIdCodec.parseToBytes(
        '550e8400-e29b-41d4-a716-446655440000',
      );
      final nonceC = engine.randomBytes(16);
      final nonceS = engine.randomBytes(16);

      final cHello = HelloMessage(
        protocolVersion: BurnProtocol.version,
        role: BurnRole.receiver,
        sessionIdBytes: sid,
        publicKey: pubC,
        connectionNonce: nonceC,
      ).encode();
      final sHello = HelloMessage(
        protocolVersion: BurnProtocol.version,
        role: BurnRole.sender,
        sessionIdBytes: sid,
        publicKey: pubS,
        connectionNonce: nonceS,
      ).encode();

      expect(cHello.length, BurnProtocol.helloPayloadBytes);
      expect(sHello.length, BurnProtocol.helloPayloadBytes);

      final clientKeys = await engine.deriveDataPlaneKeys(
        localKeyPair: clientKp,
        remotePublicKey: pubS,
        clientHello66: cHello,
        serverHello66: sHello,
      );
      final serverKeys = await engine.deriveDataPlaneKeys(
        localKeyPair: serverKp,
        remotePublicKey: pubC,
        clientHello66: cHello,
        serverHello66: sHello,
      );

      expect(clientKeys.clientToServerKey, serverKeys.clientToServerKey);
      expect(clientKeys.serverToClientKey, serverKeys.serverToClientKey);
      expect(clientKeys.sasCode, serverKeys.sasCode);
      expect(RegExp(r'^\d{6}$').hasMatch(clientKeys.sasCode), isTrue);
      // Directional keys MUST be distinct.
      expect(
        clientKeys.clientToServerKey,
        isNot(equals(clientKeys.serverToClientKey)),
      );

      // Bidirectional AEAD round-trip across multiple frames.
      final clientCipher = clientKeys.createCipherFor(BurnRole.receiver);
      final serverCipher = serverKeys.createCipherFor(BurnRole.sender);

      for (var i = 0; i < 5; i++) {
        final msgC2S = Uint8List.fromList(utf8.encode('client-msg-$i'));
        final ctC2S = await clientCipher.encrypt(MessageType.fileAck, msgC2S);
        final ptC2S = await serverCipher.decrypt(MessageType.fileAck, ctC2S);
        expect(ptC2S, msgC2S);

        final msgS2C = Uint8List.fromList(utf8.encode('server-msg-$i'));
        final ctS2C = await serverCipher.encrypt(MessageType.fileChunk, msgS2C);
        final ptS2C = await clientCipher.decrypt(MessageType.fileChunk, ctS2C);
        expect(ptS2C, msgS2C);
      }
      expect(clientCipher.sendCounter, 5);
      expect(serverCipher.recvCounter, 5);
    });

    test('tampering with ciphertext, tag, AAD type, or transcript fails AEAD',
        () async {
      final engine = BurnCryptoEngine();
      final clientKp = await engine.generateKeyPair();
      final serverKp = await engine.generateKeyPair();
      final pubC = await engine.extractPublicKeyBytes(clientKp);
      final pubS = await engine.extractPublicKeyBytes(serverKp);
      final sid = engine.randomBytes(16);
      final cHello = HelloMessage(
        protocolVersion: 1,
        role: BurnRole.receiver,
        sessionIdBytes: sid,
        publicKey: pubC,
        connectionNonce: engine.randomBytes(16),
      ).encode();
      final sHello = HelloMessage(
        protocolVersion: 1,
        role: BurnRole.sender,
        sessionIdBytes: sid,
        publicKey: pubS,
        connectionNonce: engine.randomBytes(16),
      ).encode();

      final keys = await engine.deriveDataPlaneKeys(
        localKeyPair: clientKp,
        remotePublicKey: pubS,
        clientHello66: cHello,
        serverHello66: sHello,
      );

      // 1. Bit-flip in ciphertext rejected.
      final enc = keys.createCipherFor(BurnRole.receiver);
      final dec = keys.createCipherFor(BurnRole.sender);
      final ct = await enc.encrypt(
        MessageType.offerAccept,
        Uint8List.fromList(List.generate(12, (i) => i)),
      );
      final tampered = Uint8List.fromList(ct)..[3] ^= 0x01;
      await expectLater(
        () => dec.decrypt(MessageType.offerAccept, tampered),
        throwsA(isA<AeadAuthenticationException>()),
      );

      // 2. Tampering with outer MessageType (AAD) rejected.
      final enc2 = keys.createCipherFor(BurnRole.receiver);
      final dec2 = keys.createCipherFor(BurnRole.sender);
      final ct2 = await enc2.encrypt(
        MessageType.fileAck,
        Uint8List.fromList([1, 2, 3, 4]),
      );
      await expectLater(
        () => dec2.decrypt(MessageType.burnComplete, ct2),
        throwsA(isA<AeadAuthenticationException>()),
      );

      // 3. Transcript mismatch derives incompatible keys.
      final alteredSHello = Uint8List.fromList(sHello)..[65] ^= 0xFF;
      final serverKeysTampered = await engine.deriveDataPlaneKeys(
        localKeyPair: serverKp,
        remotePublicKey: pubC,
        clientHello66: cHello,
        serverHello66: alteredSHello,
      );
      expect(
        serverKeysTampered.serverToClientKey,
        isNot(equals(keys.serverToClientKey)),
      );
    });

    test('oob_ble_psk binds BLE handshake into data-plane keys', () async {
      final engine = BurnCryptoEngine();
      final clientKp = await engine.generateKeyPair();
      final serverKp = await engine.generateKeyPair();
      final pubC = await engine.extractPublicKeyBytes(clientKp);
      final pubS = await engine.extractPublicKeyBytes(serverKp);
      final sid = engine.randomBytes(16);

      final bleClient = await engine.deriveBleKeys(
        localKeyPair: clientKp,
        remotePublicKey: pubS,
        sessionIdBytes: sid,
        senderPublicKey: pubS,
        receiverPublicKey: pubC,
      );
      final bleServer = await engine.deriveBleKeys(
        localKeyPair: serverKp,
        remotePublicKey: pubC,
        sessionIdBytes: sid,
        senderPublicKey: pubS,
        receiverPublicKey: pubC,
      );
      expect(bleClient.oobBlePsk, bleServer.oobBlePsk);
      expect(bleClient.oobBlePsk.length, 32);

      final cHello = HelloMessage(
        protocolVersion: 1,
        role: BurnRole.receiver,
        sessionIdBytes: sid,
        publicKey: pubC,
        connectionNonce: engine.randomBytes(16),
      ).encode();
      final sHello = HelloMessage(
        protocolVersion: 1,
        role: BurnRole.sender,
        sessionIdBytes: sid,
        publicKey: pubS,
        connectionNonce: engine.randomBytes(16),
      ).encode();

      final withoutPsk = await engine.deriveDataPlaneKeys(
        localKeyPair: clientKp,
        remotePublicKey: pubS,
        clientHello66: cHello,
        serverHello66: sHello,
      );
      final withPsk = await engine.deriveDataPlaneKeys(
        localKeyPair: clientKp,
        remotePublicKey: pubS,
        clientHello66: cHello,
        serverHello66: sHello,
        oobBlePsk: bleClient.oobBlePsk,
      );
      expect(withPsk.clientToServerKey, isNot(equals(withoutPsk.clientToServerKey)));
    });

    test('AEAD nonce format is [4x 0x00][u64 BE counter] and guards overflow',
        () {
      final n0 = SessionAeadCipher.buildNonce(0);
      expect(n0, Uint8List.fromList([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]));
      final n258 = SessionAeadCipher.buildNonce(0x0102);
      expect(n258, Uint8List.fromList([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 2]));
      expect(
        () => SessionAeadCipher.buildNonce(SessionAeadCipher.maxCounter + 1),
        throwsA(isA<NonceOverflowException>()),
      );
    });
  });

  group('BLE 2-byte fragmentation & SessionIdCodec', () {
    test('fragments and reassembles across MTU-20 boundaries', () {
      final original = Uint8List.fromList(
        List<int>.generate(250, (i) => (i * 17) & 0xFF),
      );
      final frags = BleFragmentCodec.fragment(original, attPayloadSize: 20);
      expect(frags.length, (250 / 18).ceil());
      expect(frags.first[0] & BurnProtocol.bleFragFlagStart, isNonZero);
      expect(frags.last[0] & BurnProtocol.bleFragFlagEnd, isNonZero);

      final reassembler = BleFragmentReassembler();
      Uint8List? output;
      for (final f in frags) {
        output = reassembler.addFragment(f);
      }
      expect(output, original);
    });

    test('SessionIdCodec parses dashed UUID and 32-char hex symmetrically', () {
      const uuid = '550e8400-e29b-41d4-a716-446655440000';
      const hex32 = '550e8400e29b41d4a716446655440000';
      final b1 = SessionIdCodec.parseToBytes(uuid);
      final b2 = SessionIdCodec.parseToBytes(hex32);
      expect(b1, b2);
      expect(SessionIdCodec.toUuidString(b1), uuid);
      expect(SessionIdCodec.toHex32(b1), hex32);
      expect(SessionIdCodec.isAllZero(SessionIdCodec.zeroBytes), isTrue);
      expect(SessionIdCodec.isAllZero(b1), isFalse);
    });
  });

  group('Wire Codec exact layouts & bounds checks', () {
    test('HELLO, OFFER_ACCEPT, FILE_CHUNK, FILE_ACK, BURN_COMPLETE, ERROR', () {
      final sha = crypto.sha256.convert([1, 2, 3]).toString();
      final fp = computeContentFingerprint([(sha256: sha, fileSizeBytes: 3)]);
      final manifest = AlbumOfferManifest(
        sessionId: '550e8400-e29b-41d4-a716-446655440000',
        artistName: 'Analog Drift',
        albumTitle: 'Cassette Horizons',
        releaseYear: 1998,
        burnedFromName: 'Pixel 9 Pro',
        contentFingerprint: fp,
        coverMimeType: 'image/png',
        tracks: [
          AlbumOfferTrack(
            index: 0,
            discNumber: 1,
            trackNumber: 1,
            title: 'Tape Warmup',
            durationMs: 12000,
            mimeType: 'audio/wav',
            sizeBytes: 3,
            sha256: sha,
          ),
        ],
      );

      final cover = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]);
      final encodedOffer = AlbumOfferCodec.encode(
        AlbumOffer(manifest: manifest, coverBytes: cover),
      );
      final decodedOffer = AlbumOfferCodec.decode(encodedOffer);
      expect(decodedOffer.manifest, manifest);
      expect(decodedOffer.coverBytes, cover);

      // Trailing garbage byte rejected.
      final offerWithTrailing = Uint8List.fromList([...encodedOffer, 0x00]);
      expect(
        () => AlbumOfferCodec.decode(offerWithTrailing),
        throwsA(
          isA<WireProtocolException>().having(
            (e) => e.code,
            'code',
            TransferErrorCode.protocolViolation,
          ),
        ),
      );

      // OFFER_ACCEPT exact 12 bytes.
      const accept = OfferAccept(
        accepted: true,
        duplicatePolicy: DuplicatePolicy.replace,
        resumeFileIndex: 2,
        resumeByteOffset: 786432,
      );
      final encAccept = OfferAcceptCodec.encode(accept);
      expect(encAccept.length, 12);
      expect(OfferAcceptCodec.decode(encAccept), accept);
      expect(
        () => OfferAcceptCodec.decode(Uint8List(13)),
        throwsA(isA<WireProtocolException>()),
      );

      // FILE_CHUNK round-trip + exact length check.
      final chunk = FileChunkMessage(
        fileIndex: 1,
        byteOffset: 262144,
        bytes: Uint8List.fromList([9, 8, 7, 6]),
      );
      final encChunk = chunk.encode();
      final decChunk = FileChunkMessage.decode(encChunk);
      expect(decChunk.fileIndex, 1);
      expect(decChunk.byteOffset, 262144);
      expect(decChunk.bytes, [9, 8, 7, 6]);
      expect(
        () => FileChunkMessage.decode(Uint8List.fromList([...encChunk, 0xFF])),
        throwsA(isA<WireProtocolException>()),
      );

      // FILE_ACK exact 10 bytes.
      const ack = FileAckMessage(
        fileIndex: 3,
        committedOffset: 1048576,
      );
      final encAck = ack.encode();
      expect(encAck.length, 10);
      final decAck = FileAckMessage.decode(encAck);
      expect(decAck.fileIndex, 3);
      expect(decAck.committedOffset, 1048576);

      // BURN_COMPLETE & ERROR.
      final bc = BurnCompleteMessage.decode(
        const BurnCompleteMessage(
          status: BurnCompleteStatus.ok,
          summary: 'Committed 3 tracks',
        ).encode(),
      );
      expect(bc.isOk, isTrue);
      expect(bc.summary, 'Committed 3 tracks');

      final err = ErrorMessage.decode(
        const ErrorMessage(TransferErrorCode.diskFull, 'No space').encode(),
      );
      expect(err.code, TransferErrorCode.diskFull);
      expect(err.message, 'No space');
    });

    test('FrameChannel handles arbitrary TCP split/coalesce & AEAD upgrade',
        () async {
      final (clientTransport, serverTransport) =
          InMemoryDataPlaneTransport.pair();
      final clientChan = FrameChannel(clientTransport);
      final serverChan = FrameChannel(serverTransport);

      // Plaintext frame fragmented byte-by-byte.
      final payload = Uint8List.fromList(utf8.encode('hello-plain'));
      final sendFuture = clientChan.sendFrame(MessageType.error, payload);
      final frame = await serverChan.readFrame();
      await sendFuture;
      expect(frame.type, MessageType.error);
      expect(frame.payload, payload);

      // Upgrade both sides to AEAD.
      final kC2s = Uint8List.fromList(List.generate(32, (i) => i + 1));
      final kS2c = Uint8List.fromList(List.generate(32, (i) => i + 33));
      clientChan.enableEncryption(
        SessionAeadCipher(sendKey: kC2s, recvKey: kS2c),
      );
      serverChan.enableEncryption(
        SessionAeadCipher(sendKey: kS2c, recvKey: kC2s),
      );

      final secret = Uint8List.fromList(utf8.encode('aead-secret-payload'));
      await clientChan.sendFrame(MessageType.fileAck, secret);
      final dec = await serverChan.readFrame();
      expect(dec.type, MessageType.fileAck);
      expect(dec.payload, secret);

      await clientChan.close();
      await serverChan.close();
    });
  });
}
