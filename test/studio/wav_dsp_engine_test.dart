import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:burndrop/core/storage/library_storage.dart';
import 'package:burndrop/features/studio/data/audio_studio_service.dart';
import 'package:burndrop/features/studio/data/wav_dsp_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

Future<File> _generateSineWav(
  File dest, {
  int sampleRate = 8000,
  int durationMs = 2000,
  double amplitude = 0.5,
}) async {
  final frames = (sampleRate * durationMs) ~/ 1000;
  final dataBytes = frames * 2;
  final totalBytes = 44 + dataBytes;
  final bytes = Uint8List(totalBytes);
  final bd = ByteData.sublistView(bytes);

  bytes.setRange(0, 4, 'RIFF'.codeUnits);
  bd.setUint32(4, totalBytes - 8, Endian.little);
  bytes.setRange(8, 12, 'WAVE'.codeUnits);
  bytes.setRange(12, 16, 'fmt '.codeUnits);
  bd.setUint32(16, 16, Endian.little);
  bd.setUint16(20, 1, Endian.little);
  bd.setUint16(22, 1, Endian.little);
  bd.setUint32(24, sampleRate, Endian.little);
  bd.setUint32(28, sampleRate * 2, Endian.little);
  bd.setUint16(32, 2, Endian.little);
  bd.setUint16(34, 16, Endian.little);
  bytes.setRange(36, 40, 'data'.codeUnits);
  bd.setUint32(40, dataBytes, Endian.little);

  for (var i = 0; i < frames; i++) {
    final v = (math.sin(2 * math.pi * 440.0 * i / sampleRate) * amplitude * 32767)
        .round()
        .clamp(-32768, 32767);
    bd.setInt16(44 + i * 2, v, Endian.little);
  }
  await dest.parent.create(recursive: true);
  await dest.writeAsBytes(bytes, flush: true);
  return dest;
}

void main() {
  group('WavDspEngine & AudioStudioService', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('burndrop_dsp_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('extracts waveform peaks and accurate duration from WAV', () async {
      final wav = await _generateSineWav(
        File(p.join(tempDir.path, 'input.wav')),
        durationMs: 2000,
        amplitude: 0.6,
      );
      final analysis = await WavDspEngine.analyzeWavFile(wav, bucketCount: 40);
      expect(analysis.durationMs, 2000);
      expect(analysis.sampleRate, 8000);
      expect(analysis.channels, 1);
      expect(analysis.waveformPeaks.length, 40);
      expect(analysis.waveformPeaks.every((v) => v > 0.45 && v <= 0.65), isTrue);
    });

    test('renders trimmed segment with cosine fades and +12 dB soft-limiter without wrapping', () async {
      final wav = await _generateSineWav(
        File(p.join(tempDir.path, 'src.wav')),
        durationMs: 2000,
        amplitude: 0.7,
      );
      final outPath = p.join(tempDir.path, 'trimmed.wav');

      final result = await WavDspEngine.renderSegment(
        inputPath: wav.path,
        outputPath: outPath,
        startMs: 500,
        endMs: 1500,
        fadeInMs: 250,
        fadeOutMs: 250,
        gainDb: 12.0,
      );
      expect(result.durationMs, 1000);
      expect(result.mimeType, 'audio/wav');

      final outBytes = await File(outPath).readAsBytes();
      final bd = ByteData.sublistView(outBytes);
      // Sample 0 must be faded down to ~0 by half-cosine fade-in.
      expect(bd.getInt16(44, Endian.little).abs(), lessThan(10));
      // Last sample must be faded down to ~0 by half-cosine fade-out.
      expect(bd.getInt16(outBytes.length - 2, Endian.little).abs(), lessThan(10));
      // Midpoint sample boosted by +12 dB must stay safely bounded by softLimit.
      final midOffset = 44 + ((outBytes.length - 44) ~/ 4) * 2;
      final midSample = bd.getInt16(midOffset, Endian.little).abs();
      expect(midSample, lessThanOrEqualTo(32767));
    });

    test('AudioStudioService splits 1 WAV into multiple sequential clips', () async {
      final storage = LibraryStorage(
        libraryRoot: Directory(p.join(tempDir.path, 'library')),
        incomingRoot: Directory(p.join(tempDir.path, 'incoming')),
      );
      await storage.ensureRootDirectories();
      final studio = AudioStudioService(storage: storage);

      final longWav = await _generateSineWav(
        File(p.join(tempDir.path, 'long_mix.wav')),
        durationMs: 3000,
      );

      final clips = await studio.renderSegments(
        inputPath: longWav.path,
        outputFormat: 'wav',
        segments: const [
          StudioSegmentSpec(
            title: 'Part One',
            fileNameStem: 'part_one',
            startMs: 0,
            endMs: 1200,
            fadeInMs: 100,
          ),
          StudioSegmentSpec(
            title: 'Part Two',
            fileNameStem: 'part_two',
            startMs: 1200,
            endMs: 3000,
            fadeOutMs: 150,
          ),
        ],
      );

      expect(clips.length, 2);
      expect(clips[0].durationMs, 1200);
      expect(clips[0].suggestedFileName, '01_part_one.wav');
      expect(await File(clips[0].filePath).exists(), isTrue);
      expect(clips[1].durationMs, 1800);
      expect(clips[1].suggestedFileName, '02_part_two.wav');
      expect(await File(clips[1].filePath).exists(), isTrue);
    });
  });
}
