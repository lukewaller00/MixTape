import 'dart:convert';

import 'package:burndrop/core/models/content_fingerprint.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ContentFingerprint (burndrop-fp-v1)', () {
    const hashA =
        'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    const hashB =
        'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

    test('matches exact burndrop-fp-v1 canonical UTF-8 payload', () {
      const expectedPayload = 'burndrop-fp-v1\n$hashA:1024\n$hashB:2048';
      final expected =
          crypto.sha256.convert(utf8.encode(expectedPayload)).toString();

      final actual = computeContentFingerprint([
        (sha256: hashB.toUpperCase(), fileSizeBytes: 2048),
        (sha256: hashA, fileSizeBytes: 1024),
      ]);

      expect(actual, expected);
      expect(actual.length, 64);
      expect(actual, actual.toLowerCase());
    });

    test('is order-independent and matches ContentFingerprint.compute', () {
      final fp1 = ContentFingerprint.compute(const [
        TrackHashSize(sha256: hashA, fileSizeBytes: 100),
        TrackHashSize(sha256: hashB, fileSizeBytes: 200),
      ]);
      final fp2 = ContentFingerprint.compute(const [
        TrackHashSize(sha256: hashB, fileSizeBytes: 200),
        TrackHashSize(sha256: hashA, fileSizeBytes: 100),
      ]);
      expect(fp1, fp2);
    });

    test('changes when track size or digest changes', () {
      final base = ContentFingerprint.compute(const [
        TrackHashSize(sha256: hashA, fileSizeBytes: 100),
      ]);
      final diffSize = ContentFingerprint.compute(const [
        TrackHashSize(sha256: hashA, fileSizeBytes: 101),
      ]);
      final diffHash = ContentFingerprint.compute(const [
        TrackHashSize(sha256: hashB, fileSizeBytes: 100),
      ]);

      expect(base, isNot(diffSize));
      expect(base, isNot(diffHash));
    });
  });
}
