import 'dart:typed_data';

import 'package:burndrop/core/models/models.dart';
import 'package:burndrop/features/burn/data/burn_data.dart';
import 'package:burndrop/features/burn/domain/burn_domain.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('BurnQrCodec — BURN1 binary QR payload', () {
    test('round-trips Same-LAN QR payload without hotspot credentials', () {
      final sid = SessionIdCodec.parseToBytes(
        '550e8400-e29b-41d4-a716-446655440000',
      );
      final nonce = Uint8List.fromList([0xDE, 0xAD, 0xBE, 0xEF]);
      final pubS = Uint8List.fromList(List.generate(32, (i) => (i * 7) & 0xFF));

      final original = BurnQrPayload(
        sessionIdBytes: sid,
        sessionNonce: nonce,
        senderPublicKey: pubS,
        host: '192.168.1.42',
        port: 49152,
        deviceLabel: 'Pixel 9 Pro',
        hasLanEndpoint: true,
      );

      final encoded = BurnQrCodec.encode(original);
      expect(encoded.startsWith('BURN1:'), isTrue);
      // Unpadded base64url (no '=' padding).
      expect(encoded.contains('='), isFalse);
      // Compact enough for low-version crisp QR code.
      expect(encoded.length, lessThan(160));

      final decoded = BurnQrCodec.decode(encoded);
      expect(decoded, original);
      expect(decoded.hasHotspotCreds, isFalse);
      expect(decoded.hasLanEndpoint, isTrue);
      expect(decoded.sessionIdUuid, '550e8400-e29b-41d4-a716-446655440000');
      expect(decoded.sessionNonceHex, 'deadbeef');
    });

    test('round-trips off-grid Hotspot QR payload with SSID + WPA2 passphrase',
        () {
      final sid = SessionIdCodec.parseToBytes(
        '12345678-1234-4123-8123-123456789abc',
      );
      final nonce = Uint8List.fromList([0x01, 0x23, 0x45, 0x67]);
      final pubS = Uint8List.fromList(List.generate(32, (i) => 255 - i));

      final original = BurnQrPayload(
        sessionIdBytes: sid,
        sessionNonce: nonce,
        senderPublicKey: pubS,
        host: '192.168.43.1',
        port: 54321,
        hotspotSsid: 'AndroidShare_8821',
        hotspotPassphrase: 'burn-cd-pass-99',
        deviceLabel: 'Maya’s Pixel',
        hasLanEndpoint: false,
      );

      final encoded = BurnQrCodec.encode(original);
      expect(encoded.startsWith('BURN1:'), isTrue);
      expect(encoded.contains('='), isFalse);

      final decoded = BurnQrCodec.decode(encoded);
      expect(decoded, original);
      expect(decoded.hasHotspotCreds, isTrue);
      expect(decoded.hotspotSsid, 'AndroidShare_8821');
      expect(decoded.hotspotPassphrase, 'burn-cd-pass-99');
      expect(decoded.host, '192.168.43.1');
      expect(decoded.port, 54321);
      expect(decoded.deviceLabel, 'Maya’s Pixel');
    });

    test('rejects invalid prefix, truncated data, and trailing garbage', () {
      expect(() => BurnQrCodec.decode('https://example.com'), throwsFormatException);
      expect(() => BurnQrCodec.decode('BURN1:'), throwsFormatException);
      expect(() => BurnQrCodec.decode('BURN1:AAAA'), throwsFormatException);

      // Valid QR with 1 appended garbage byte fails decode.
      final valid = BurnQrCodec.encode(
        BurnQrPayload(
          sessionIdBytes: Uint8List(16)..[0] = 1,
          sessionNonce: Uint8List(4)..[0] = 2,
          senderPublicKey: Uint8List(32)..[0] = 3,
          host: '10.0.0.5',
          port: 8080,
          deviceLabel: 'Test',
        ),
      );
      // Appending extra base64url chars decodes to trailing bytes.
      expect(() => BurnQrCodec.decode('${valid}AA'), throwsFormatException);
    });
  });

  group('TransferStateMachine', () {
    test('allows complete proximity & resumable lifecycles and notifies listeners',
        () {
      final sm = TransferStateMachine();
      final log = <String>[];
      sm.addListener((from, to) => log.add('${from.name}->${to.name}'));

      sm.transition(TransferState.readyToBurn);
      sm.transition(TransferState.proximityLockOn);
      sm.transition(TransferState.bleHandshake);
      sm.transition(TransferState.transportNegotiation);
      sm.transition(TransferState.dataPlaneConnecting);
      sm.transition(TransferState.burning);
      // Mid-burn drop -> pausedResumable -> reconnect -> burn -> verify -> completed -> idle
      sm.transition(TransferState.pausedResumable);
      sm.transition(TransferState.dataPlaneConnecting);
      sm.transition(TransferState.burning);
      sm.transition(TransferState.verifying);
      sm.transition(TransferState.completed);
      sm.transition(TransferState.idle);

      expect(sm.state, TransferState.idle);
      expect(log.length, 12);
      expect(log.first, 'idle->readyToBurn');
      expect(log.last, 'completed->idle');
    });

    test('allows resume_file_index == track_count direct verifying shortcut',
        () {
      final sm = TransferStateMachine(initial: TransferState.dataPlaneConnecting);
      sm.transition(TransferState.verifying);
      sm.transition(TransferState.completed);
      expect(sm.state, TransferState.completed);
    });

    test('rejects illegal state jumps with InvalidTransitionException', () {
      final sm = TransferStateMachine();
      expect(
        () => sm.transition(TransferState.burning),
        throwsA(isA<InvalidTransitionException>()),
      );
      expect(
        () => sm.transition(TransferState.completed),
        throwsA(isA<InvalidTransitionException>()),
      );

      sm.transition(TransferState.readyToReceive);
      sm.transition(TransferState.dataPlaneConnecting);
      sm.transition(TransferState.burning);
      sm.transition(TransferState.verifying);
      // Cannot pause during final atomic verify/commit.
      expect(
        () => sm.transition(TransferState.pausedResumable),
        throwsA(isA<InvalidTransitionException>()),
      );
      sm.reset();
      expect(sm.state, TransferState.idle);
    });

    test('TransferState.dbValue matches TransferSessionStates constants 1:1', () {
      for (final s in TransferState.values) {
        expect(TransferSessionStates.all.contains(s.dbValue), isTrue);
        expect(TransferState.fromDb(s.dbValue), s);
      }
    });
  });

  group('AlbumOfferManifest validation', () {
    AlbumOfferManifest makeValid({String mimeType = 'audio/wav'}) {
      final sha = crypto.sha256.convert([10, 20, 30, 40]).toString();
      final fp = computeContentFingerprint([(sha256: sha, fileSizeBytes: 4)]);
      return AlbumOfferManifest(
        sessionId: '550e8400-e29b-41d4-a716-446655440000',
        artistName: 'Björkholm Trio',
        albumTitle: 'Nordic Static',
        releaseYear: 2004,
        burnedFromName: 'Pixel 9',
        contentFingerprint: fp,
        tracks: [
          AlbumOfferTrack(
            index: 0,
            title: 'Fjord Pulse',
            mimeType: mimeType,
            sizeBytes: 4,
            sha256: sha,
          ),
        ],
      );
    }

    test('accepts valid manifest and flags OGG/Opus for iOS warning', () {
      final wav = makeValid(mimeType: 'audio/wav');
      wav.validate();
      expect(wav.hasIosUnsupportedCodecsInAlbum, isFalse);

      final ogg = makeValid(mimeType: 'audio/ogg');
      ogg.validate();
      expect(ogg.hasIosUnsupportedCodecsInAlbum, isTrue);
    });

    test('rejects disallowed MIME type and tampered content_fingerprint', () {
      final badMime = makeValid(mimeType: 'application/x-msdownload');
      expect(
        badMime.validate,
        throwsA(
          isA<ManifestValidationException>().having(
            (e) => e.errorCode,
            'errorCode',
            TransferErrorCode.unsupportedCodec,
          ),
        ),
      );

      final valid = makeValid();
      final badFpJson = valid.toJson()
        ..['content_fingerprint'] = '0' * 64;
      expect(
        () => AlbumOfferManifest.fromJson(badFpJson),
        throwsA(isA<ManifestValidationException>()),
      );
    });
  });
}
