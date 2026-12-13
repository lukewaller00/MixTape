import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../core/models/models.dart';
import '../../core/storage/library_storage.dart';

const _uuid = Uuid();

typedef SampleLoadProgressCallback = void Function(
  int completedAlbums,
  int totalAlbums,
  String currentAlbumTitle,
);

@immutable
class SampleLoadResult {
  const SampleLoadResult({
    required this.addedAlbums,
    required this.skippedCount,
  });

  final List<Album> addedAlbums;
  final int skippedCount;

  int get addedCount => addedAlbums.length;
}

@immutable
class _SampleTrackSpec {
  const _SampleTrackSpec({
    required this.trackNumber,
    required this.title,
    required this.chordMidi,
    required this.arpPattern,
    required this.tempoBpm,
  });

  final int trackNumber;
  final String title;
  final List<int> chordMidi;
  final List<int> arpPattern;
  final double tempoBpm;
}

@immutable
class _SampleAlbumSpec {
  const _SampleAlbumSpec({
    required this.artistName,
    required this.albumTitle,
    required this.releaseYear,
    required this.tracks,
    required this.coverThemeIndex,
    this.burnedFromName,
    this.burnedAt,
  });

  final String artistName;
  final String albumTitle;
  final int releaseYear;
  final List<_SampleTrackSpec> tracks;
  final int coverThemeIndex;
  final String? burnedFromName;
  final DateTime? burnedAt;
}

/// Locked 4 built-in sample albums (`docs/ARCHITECTURE.md` §8).
final List<_SampleAlbumSpec> _kSampleAlbumSpecs = [
  const _SampleAlbumSpec(
    artistName: 'Analog Drift',
    albumTitle: 'Cassette Horizons',
    releaseYear: 1998,
    coverThemeIndex: 0,
    tracks: [
      _SampleTrackSpec(
        trackNumber: 1,
        title: 'Tape Warmup',
        chordMidi: [57, 60, 64, 67], // Am7
        arpPattern: [0, 1, 2, 3, 2, 1],
        tempoBpm: 92,
      ),
      _SampleTrackSpec(
        trackNumber: 2,
        title: 'Oxide Sky',
        chordMidi: [53, 57, 60, 64], // Fmaj7
        arpPattern: [0, 2, 1, 3, 2, 0],
        tempoBpm: 84,
      ),
      _SampleTrackSpec(
        trackNumber: 3,
        title: 'Side B Fade',
        chordMidi: [55, 59, 62, 66], // Gmaj7
        arpPattern: [3, 2, 1, 0, 1, 2],
        tempoBpm: 78,
      ),
    ],
  ),
  const _SampleAlbumSpec(
    artistName: 'Björkholm Trio',
    albumTitle: 'Nordic Static',
    releaseYear: 2004,
    coverThemeIndex: 1,
    tracks: [
      _SampleTrackSpec(
        trackNumber: 1,
        title: 'Fjord Pulse',
        chordMidi: [50, 57, 62, 65], // Dm(add9)
        arpPattern: [0, 1, 3, 2, 0, 3],
        tempoBpm: 100,
      ),
      _SampleTrackSpec(
        trackNumber: 2,
        title: 'Glass Harmonics',
        chordMidi: [58, 62, 65, 69], // Bbmaj7
        arpPattern: [0, 3, 1, 2, 3, 1],
        tempoBpm: 96,
      ),
      _SampleTrackSpec(
        trackNumber: 3,
        title: 'Aurora Loop',
        chordMidi: [55, 60, 64, 67], // C/G
        arpPattern: [1, 2, 3, 2, 1, 0],
        tempoBpm: 88,
      ),
    ],
  ),
  _SampleAlbumSpec(
    artistName: 'The Midnight Press',
    albumTitle: 'Late Night FM',
    releaseYear: 2019,
    coverThemeIndex: 2,
    burnedFromName: "Maya's Pixel",
    burnedAt: DateTime.utc(2026, 2, 14, 21, 15),
    tracks: const [
      _SampleTrackSpec(
        trackNumber: 1,
        title: 'Dead Air',
        chordMidi: [52, 55, 59, 62], // Em7
        arpPattern: [0, 2, 3, 1, 2, 0],
        tempoBpm: 108,
      ),
      _SampleTrackSpec(
        trackNumber: 2,
        title: 'Tower Lights',
        chordMidi: [48, 55, 59, 64], // Cmaj7
        arpPattern: [0, 1, 2, 3, 1, 2],
        tempoBpm: 112,
      ),
      _SampleTrackSpec(
        trackNumber: 3,
        title: 'Sign-Off Static',
        chordMidi: [54, 57, 61, 64], // F#m7
        arpPattern: [3, 1, 2, 0, 2, 3],
        tempoBpm: 94,
      ),
    ],
  ),
  const _SampleAlbumSpec(
    artistName: 'Zero Signal',
    albumTitle: 'Subway Dubs',
    releaseYear: 2023,
    coverThemeIndex: 3,
    tracks: [
      _SampleTrackSpec(
        trackNumber: 1,
        title: 'Platform 4',
        chordMidi: [45, 52, 57, 60], // Am dub
        arpPattern: [0, 0, 2, 1, 3, 2],
        tempoBpm: 118,
      ),
      _SampleTrackSpec(
        trackNumber: 2,
        title: 'Third Rail',
        chordMidi: [43, 50, 55, 58], // Gm dub
        arpPattern: [0, 1, 0, 3, 2, 1],
        tempoBpm: 122,
      ),
      _SampleTrackSpec(
        trackNumber: 3,
        title: 'Last Local',
        chordMidi: [46, 53, 58, 62], // Bbmaj
        arpPattern: [0, 2, 1, 2, 3, 0],
        tempoBpm: 110,
      ),
    ],
  ),
];

/// Synthesizes 4 real, locally playable PCM WAV demo albums + 256x256 PNG cover
/// art on device with zero bundled binary assets (`docs/ARCHITECTURE.md` §8).
class SampleAlbumGenerator {
  SampleAlbumGenerator({
    required this.libraryRepository,
    required this.storage,
    this.trackDurationSeconds = 12,
  });

  static const int sampleRateHz = 44100;
  static const int bitsPerSample = 16;
  static const int channels = 1;
  static const int coverSizePx = 256;

  final LibraryRepository libraryRepository;
  final LibraryStorage storage;

  /// Duration of each generated WAV track in seconds (locked default: 12s = 1,058,444 B).
  final int trackDurationSeconds;

  int get sampleAlbumCount => _kSampleAlbumSpecs.length;

  /// Generates and commits all 4 locked sample albums inside background isolates.
  /// Strictly idempotent: silently skips any sample album whose canonical
  /// `content_fingerprint` already exists in the library.
  Future<SampleLoadResult> loadSampleAlbums({
    SampleLoadProgressCallback? onProgress,
  }) async {
    final added = <Album>[];
    var skipped = 0;

    for (var i = 0; i < _kSampleAlbumSpecs.length; i++) {
      final spec = _kSampleAlbumSpecs[i];
      onProgress?.call(i, _kSampleAlbumSpecs.length, spec.albumTitle);

      final stagingId = 'sample-${_uuid.v4()}';
      final stagingDir = await storage.createStagingDir(stagingId);

      try {
        final durationSec = trackDurationSeconds;
        final synthesized = await Isolate.run(
          () => _synthesizeAlbumIntoStaging(
            stagingDirPath: stagingDir.path,
            spec: spec,
            durationSeconds: durationSec,
          ),
        );

        final stagedTracks = [
          for (var tIdx = 0; tIdx < spec.tracks.length; tIdx++)
            StagedTrack(
              stagedRelativePath: 'tracks/$tIdx.part',
              originalFilename:
                  '01_${spec.tracks[tIdx].trackNumber.toString().padLeft(2, '0')}_${spec.tracks[tIdx].title}.wav',
              title: spec.tracks[tIdx].title,
              mimeType: 'audio/wav',
              fileSizeBytes: synthesized.trackSizes[tIdx],
              sha256: synthesized.trackHashes[tIdx],
              discNumber: 1,
              trackNumber: spec.tracks[tIdx].trackNumber,
              durationMs: durationSec * 1000,
            ),
        ];

        final commit = StagedAlbumCommit(
          stagingDirPath: stagingDir.path,
          artistName: spec.artistName,
          albumTitle: spec.albumTitle,
          releaseYear: spec.releaseYear,
          coverStagedRelativePath: 'cover.part',
          coverExtension: 'png',
          burnedFromName: spec.burnedFromName,
          burnedAt: spec.burnedAt,
          isSample: true,
          tracks: stagedTracks,
          verifyTrackDigests: true,
        );

        // Strict idempotency check by canonical content_fingerprint.
        final existing =
            await libraryRepository.findByFingerprint(commit.contentFingerprint);
        if (existing.isNotEmpty) {
          skipped++;
          await storage.deleteStagingPath(stagingDir.path);
          continue;
        }

        final album = await libraryRepository.commitStagedAlbum(commit);
        added.add(album);
      } catch (_) {
        try {
          await storage.deleteStagingPath(stagingDir.path);
        } catch (_) {}
        rethrow;
      }
    }

    onProgress?.call(
      _kSampleAlbumSpecs.length,
      _kSampleAlbumSpecs.length,
      'Complete',
    );
    return SampleLoadResult(addedAlbums: added, skippedCount: skipped);
  }

  /// Removes all sample albums (`is_sample = 1`) and their sandbox files.
  Future<int> removeSampleAlbums() => libraryRepository.deleteSampleAlbums();

  /// Pure-Dart 44.1 kHz, 16-bit signed LE mono PCM WAV generator.
  static Uint8List synthesizeWavBytes({
    required List<int> chordMidi,
    required List<int> arpPattern,
    required double tempoBpm,
    int durationSeconds = 12,
  }) {
    const sampleRate = sampleRateHz;
    final sampleCount = sampleRate * durationSeconds;
    final dataBytes = sampleCount * 2;
    final totalBytes = 44 + dataBytes;
    final buffer = Uint8List(totalBytes);
    final header = ByteData.sublistView(buffer, 0, 44);

    // RIFF header
    buffer.setRange(0, 4, const [0x52, 0x49, 0x46, 0x46]); // "RIFF"
    header.setUint32(4, 36 + dataBytes, Endian.little);
    buffer.setRange(8, 12, const [0x57, 0x41, 0x56, 0x45]); // "WAVE"

    // fmt  subchunk (PCM = 1)
    buffer.setRange(12, 16, const [0x66, 0x6D, 0x74, 0x20]); // "fmt "
    header.setUint32(16, 16, Endian.little); // PCM subchunk size
    header.setUint16(20, 1, Endian.little); // AudioFormat = PCM
    header.setUint16(22, channels, Endian.little);
    header.setUint32(24, sampleRate, Endian.little);
    header.setUint32(28, sampleRate * channels * 2, Endian.little); // ByteRate
    header.setUint16(32, channels * 2, Endian.little); // BlockAlign
    header.setUint16(34, bitsPerSample, Endian.little);

    // data subchunk
    buffer.setRange(36, 40, const [0x64, 0x61, 0x74, 0x61]); // "data"
    header.setUint32(40, dataBytes, Endian.little);

    final pcm = ByteData.sublistView(buffer, 44);
    final freqs = chordMidi
        .map((m) => 440.0 * math.pow(2.0, (m - 69) / 12.0).toDouble())
        .toList(growable: false);
    final rootFreq = freqs.first * 0.5;
    final stepDurationSec = 60.0 / (tempoBpm * 2.0); // eighth notes
    final samplesPerStep = (stepDurationSec * sampleRate).round().clamp(1, sampleCount);
    final fadeSamples = (sampleRate * 0.35).round();
    const twoPiOverSr = (2.0 * math.pi) / sampleRate;

    final omegaRoot = rootFreq * twoPiOverSr;
    final omegas = freqs.map((f) => f * twoPiOverSr).toList(growable: false);
    final arpLen = arpPattern.length;

    for (var i = 0; i < sampleCount; i++) {
      // Smooth overall track fade-in / fade-out envelope.
      var trackEnv = 1.0;
      if (i < fadeSamples) {
        trackEnv = i / fadeSamples;
      } else if (i > sampleCount - fadeSamples) {
        trackEnv = (sampleCount - i) / fadeSamples;
      }

      // Warm sub-bass & chord pad.
      var sample = 0.24 * math.sin(omegaRoot * i);
      for (var c = 0; c < omegas.length; c++) {
        sample += 0.11 * math.sin(omegas[c] * i);
      }

      // Plucked arpeggio voice with per-note attack/decay envelope.
      final stepIdx = i ~/ samplesPerStep;
      final stepSample = i - stepIdx * samplesPerStep;
      final notePhase = stepSample / samplesPerStep;
      final noteEnv = notePhase < 0.04
          ? notePhase / 0.04
          : math.exp(-4.2 * (notePhase - 0.04));
      final arpVoiceIdx = arpPattern[stepIdx % arpLen] % omegas.length;
      final arpOmega = omegas[arpVoiceIdx] * 2.0; // octave above pad
      sample += 0.26 *
          noteEnv *
          (0.8 * math.sin(arpOmega * i) + 0.2 * math.sin(arpOmega * 2.0 * i));

      final clamped = (sample * trackEnv * 26000.0).round().clamp(-32767, 32767);
      pcm.setInt16(i * 2, clamped, Endian.little);
    }

    return buffer;
  }

  /// Pure-Dart 256×256 RGB PNG cover art encoder using `ZLibCodec` + CRC-32.
  static Uint8List synthesizeCoverPngBytes(int themeIndex) {
    const w = coverSizePx;
    const h = coverSizePx;
    // PNG scanlines: 1 filter byte (0 = None) + w * 3 RGB bytes per row.
    final raw = Uint8List(h * (1 + w * 3));

    // Palette definitions per album theme.
    final palettes = <List<List<int>>>[
      // 0: Analog Drift — warm cassette amber / charcoal / sunset coral
      [
        [18, 16, 22],
        [235, 118, 56],
        [244, 189, 88],
        [92, 46, 72],
      ],
      // 1: Björkholm Trio — glacial cyan / deep slate / aurora mint
      [
        [14, 24, 34],
        [58, 152, 185],
        [152, 232, 214],
        [36, 72, 98],
      ],
      // 2: The Midnight Press — iridescent silver CD-R / midnight indigo / neon magenta
      [
        [15, 14, 28],
        [192, 206, 224],
        [214, 72, 164],
        [68, 92, 186],
      ],
      // 3: Zero Signal — concrete charcoal / subway yellow / signal crimson
      [
        [20, 20, 22],
        [242, 198, 44],
        [220, 56, 62],
        [64, 68, 76],
      ],
    ];
    final pal = palettes[themeIndex % palettes.length];
    const cx = w / 2.0;
    const cy = h / 2.0;

    for (var y = 0; y < h; y++) {
      final rowStart = y * (1 + w * 3);
      raw[rowStart] = 0; // Filter type 0 (None)
      final ny = y / h;

      for (var x = 0; x < w; x++) {
        final dx = x - cx;
        final dy = y - cy;
        final dist = math.sqrt(dx * dx + dy * dy);

        // Background gradient
        var r = _lerpInt(pal[0][0], pal[3][0], ny);
        var g = _lerpInt(pal[0][1], pal[3][1], ny);
        var b = _lerpInt(pal[0][2], pal[3][2], ny);

        // Subtle horizontal retro scanlines
        if (y % 4 == 0) {
          r = (r * 0.92).round();
          g = (g * 0.92).round();
          b = (b * 0.92).round();
        }

        // Album-specific geometric focal artwork
        switch (themeIndex % 4) {
          case 0: // Analog Drift: glowing sunset disc + tape horizon bands
            if (dist < 76 && (y < 146 || (y % 10) < 5)) {
              final t = ((y - 52) / 140.0).clamp(0.0, 1.0);
              r = _lerpInt(pal[2][0], pal[1][0], t);
              g = _lerpInt(pal[2][1], pal[1][1], t);
              b = _lerpInt(pal[2][2], pal[1][2], t);
            }
            if (y >= 174 && y <= 180) {
              r = pal[2][0];
              g = pal[2][1];
              b = pal[2][2];
            }
          case 1: // Björkholm Trio: diagonal Nordic strata + glass rings
            final diag = ((x + y) % 32);
            if (diag < 6 && y > 110) {
              r = _lerpInt(r, pal[1][0], 0.45);
              g = _lerpInt(g, pal[1][1], 0.45);
              b = _lerpInt(b, pal[1][2], 0.45);
            }
            if ((dist - 62).abs() < 4.5 || (dist - 88).abs() < 2.5) {
              r = pal[2][0];
              g = pal[2][1];
              b = pal[2][2];
            }
          case 2: // The Midnight Press: iridescent metallic CD-R disc
            if (dist < 94 && dist > 20) {
              final angle = math.atan2(dy, dx);
              final sheen = (0.5 + 0.5 * math.sin(angle * 3.0 + dist * 0.05));
              r = _lerpInt(pal[1][0], pal[2][0], sheen * 0.55);
              g = _lerpInt(pal[1][1], pal[3][1], (1.0 - sheen) * 0.45);
              b = _lerpInt(pal[1][2], pal[2][2], sheen * 0.65);
            } else if (dist <= 20 && dist > 14) {
              r = 230;
              g = 235;
              b = 245;
            }
          default: // Zero Signal: brutalist transit bars + concentric signal
            if ((x >= 28 && x <= 44) || (y >= 198 && y <= 212)) {
              r = pal[1][0];
              g = pal[1][1];
              b = pal[1][2];
            }
            if (dist < 68 && (dist.round() % 14) < 5) {
              r = pal[2][0];
              g = pal[2][1];
              b = pal[2][2];
            }
        }

        // Crisp subtle 2px sleeve border
        if (x < 2 || y < 2 || x >= w - 2 || y >= h - 2) {
          r = (r + 36).clamp(0, 255);
          g = (g + 36).clamp(0, 255);
          b = (b + 36).clamp(0, 255);
        }

        // Slight analog grain from coordinates (deterministic, zero RNG)
        final grain = (((x * 37 + y * 17) ^ (themeIndex * 53)) & 7) - 3;
        final px = rowStart + 1 + x * 3;
        raw[px] = (r + grain).clamp(0, 255);
        raw[px + 1] = (g + grain).clamp(0, 255);
        raw[px + 2] = (b + grain).clamp(0, 255);
      }
    }

    final compressed = Uint8List.fromList(ZLibCodec().encode(raw));
    final out = BytesBuilder(copy: false);
    // PNG signature
    out.add(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);

    // IHDR chunk
    final ihdr = ByteData(13)
      ..setUint32(0, w, Endian.big)
      ..setUint32(4, h, Endian.big)
      ..setUint8(8, 8) // bit depth = 8
      ..setUint8(9, 2) // color type = RGB (2)
      ..setUint8(10, 0) // compression = deflate
      ..setUint8(11, 0) // filter = adaptive
      ..setUint8(12, 0); // interlace = none
    _writePngChunk(out, 'IHDR', ihdr.buffer.asUint8List());
    _writePngChunk(out, 'IDAT', compressed);
    _writePngChunk(out, 'IEND', Uint8List(0));
    return out.toBytes();
  }
}

class _SynthesizedAlbumResult {
  const _SynthesizedAlbumResult({
    required this.trackSizes,
    required this.trackHashes,
  });

  final List<int> trackSizes;
  final List<String> trackHashes;
}

Future<_SynthesizedAlbumResult> _synthesizeAlbumIntoStaging({
  required String stagingDirPath,
  required _SampleAlbumSpec spec,
  required int durationSeconds,
}) async {
  final coverBytes =
      SampleAlbumGenerator.synthesizeCoverPngBytes(spec.coverThemeIndex);
  final coverFile = File(p.join(stagingDirPath, 'cover.part'));
  await coverFile.writeAsBytes(coverBytes, flush: true);

  final sizes = <int>[];
  final hashes = <String>[];
  for (var i = 0; i < spec.tracks.length; i++) {
    final trackSpec = spec.tracks[i];
    final wavBytes = SampleAlbumGenerator.synthesizeWavBytes(
      chordMidi: trackSpec.chordMidi,
      arpPattern: trackSpec.arpPattern,
      tempoBpm: trackSpec.tempoBpm,
      durationSeconds: durationSeconds,
    );
    final trackFile = File(p.join(stagingDirPath, 'tracks', '$i.part'));
    await trackFile.writeAsBytes(wavBytes, flush: true);
    sizes.add(wavBytes.length);
    hashes.add(crypto.sha256.convert(wavBytes).toString());
  }

  return _SynthesizedAlbumResult(trackSizes: sizes, trackHashes: hashes);
}

int _lerpInt(int a, int b, double t) {
  final clamped = t.clamp(0.0, 1.0);
  return (a + (b - a) * clamped).round().clamp(0, 255);
}

final Uint32List _crc32Table = () {
  final table = Uint32List(256);
  for (var n = 0; n < 256; n++) {
    var c = n;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
    }
    table[n] = c;
  }
  return table;
}();

int _crc32(List<int> typeBytes, Uint8List data) {
  var crc = 0xFFFFFFFF;
  for (final b in typeBytes) {
    crc = _crc32Table[(crc ^ b) & 0xFF] ^ (crc >>> 8);
  }
  for (final b in data) {
    crc = _crc32Table[(crc ^ b) & 0xFF] ^ (crc >>> 8);
  }
  return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}

void _writePngChunk(BytesBuilder out, String type, Uint8List data) {
  final typeBytes = type.codeUnits;
  final lenData = ByteData(4)..setUint32(0, data.length, Endian.big);
  final crcData = ByteData(4)..setUint32(0, _crc32(typeBytes, data), Endian.big);
  out
    ..add(lenData.buffer.asUint8List())
    ..add(typeBytes)
    ..add(data)
    ..add(crcData.buffer.asUint8List());
}
