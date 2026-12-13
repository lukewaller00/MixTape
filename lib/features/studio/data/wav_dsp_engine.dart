import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// Result of analyzing an audio file's duration, format, and waveform envelope.
class WavAnalysisData {
  const WavAnalysisData({
    required this.durationMs,
    required this.sampleRate,
    required this.channels,
    required this.waveformPeaks,
  });

  final int durationMs;
  final int sampleRate;
  final int channels;
  final List<double> waveformPeaks;
}

/// Result of rendering a trimmed/faded/gain-adjusted WAV segment.
class WavRenderOutput {
  const WavRenderOutput({
    required this.outputPath,
    required this.durationMs,
    required this.fileSizeBytes,
    required this.mimeType,
  });

  final String outputPath;
  final int durationMs;
  final int fileSizeBytes;
  final String mimeType;
}

/// Pure-Dart 16-bit PCM WAV DSP engine providing waveform peak extraction,
/// sample-accurate trimming, multi-segment splitting, dB gain with soft-clipping
/// limiter, and cosine fade-in/fade-out envelopes.
///
/// Used directly on desktop/unit tests and as an instant lossless path for WAV
/// files when native platform channels are unavailable.
class WavDspEngine {
  const WavDspEngine._();

  static ({
    int sampleRate,
    int channels,
    int bitsPerSample,
    int dataOffset,
    int dataByteLength,
  }) _parseHeader(Uint8List bytes) {
    if (bytes.length < 44) {
      throw const FormatException('File too small to be a valid RIFF/WAVE file.');
    }
    final bd = ByteData.sublistView(bytes);
    final riff = String.fromCharCodes(bytes.sublist(0, 4));
    final wave = String.fromCharCodes(bytes.sublist(8, 12));
    if (riff != 'RIFF' || wave != 'WAVE') {
      throw const FormatException('Not a valid RIFF/WAVE header.');
    }

    int? sampleRate;
    int? channels;
    int? bitsPerSample;
    int? audioFormat;
    int? dataOffset;
    int? dataByteLength;

    var offset = 12;
    while (offset + 8 <= bytes.length) {
      final chunkId = String.fromCharCodes(bytes.sublist(offset, offset + 4));
      final chunkSize = bd.getUint32(offset + 4, Endian.little);
      final payloadStart = offset + 8;

      if (chunkId == 'fmt ' && payloadStart + 16 <= bytes.length) {
        audioFormat = bd.getUint16(payloadStart, Endian.little);
        channels = bd.getUint16(payloadStart + 2, Endian.little);
        sampleRate = bd.getUint32(payloadStart + 4, Endian.little);
        bitsPerSample = bd.getUint16(payloadStart + 14, Endian.little);
      } else if (chunkId == 'data') {
        dataOffset = payloadStart;
        dataByteLength = math.min(chunkSize, bytes.length - payloadStart);
        break;
      }

      // RIFF chunks are word-aligned (padded to even byte boundary).
      final paddedSize = chunkSize + (chunkSize.isOdd ? 1 : 0);
      offset = payloadStart + paddedSize;
    }

    if (sampleRate == null ||
        channels == null ||
        bitsPerSample == null ||
        dataOffset == null ||
        dataByteLength == null) {
      throw const FormatException('WAV missing required fmt or data chunk.');
    }
    if (audioFormat != 1 || bitsPerSample != 16) {
      throw FormatException(
        'Only uncompressed 16-bit PCM WAV is supported by pure-Dart DSP '
        '(got format=$audioFormat, bits=$bitsPerSample).',
      );
    }
    if (channels <= 0 || sampleRate <= 0) {
      throw const FormatException('Invalid WAV sampleRate or channel count.');
    }

    return (
      sampleRate: sampleRate,
      channels: channels,
      bitsPerSample: bitsPerSample,
      dataOffset: dataOffset,
      dataByteLength: dataByteLength,
    );
  }

  /// Extracts [bucketCount] normalized `[0.0..1.0]` amplitude peaks from [wavFile].
  static Future<WavAnalysisData> analyzeWavFile(
    File wavFile, {
    int bucketCount = 120,
  }) async {
    final bytes = await wavFile.readAsBytes();
    final hdr = _parseHeader(bytes);
    final bd = ByteData.sublistView(bytes);
    final frameBytes = hdr.channels * 2;
    final totalFrames = hdr.dataByteLength ~/ frameBytes;
    final durationMs = ((totalFrames * 1000) / hdr.sampleRate).round();

    final safeBuckets = bucketCount.clamp(8, 512);
    final peaks = List<double>.filled(safeBuckets, 0.0);

    if (totalFrames > 0) {
      for (var b = 0; b < safeBuckets; b++) {
        final startFrame = (b * totalFrames) ~/ safeBuckets;
        final endFrame =
            math.max(startFrame + 1, ((b + 1) * totalFrames) ~/ safeBuckets);
        final step = math.max(1, (endFrame - startFrame) ~/ 64);
        var maxAbs = 0.0;
        for (var f = startFrame; f < endFrame && f < totalFrames; f += step) {
          final frameOffset = hdr.dataOffset + f * frameBytes;
          for (var ch = 0; ch < hdr.channels; ch++) {
            final sample = bd.getInt16(frameOffset + ch * 2, Endian.little);
            final norm = sample.abs() / 32768.0;
            if (norm > maxAbs) maxAbs = norm;
          }
        }
        peaks[b] = maxAbs.clamp(0.0, 1.0);
      }
    }

    return WavAnalysisData(
      durationMs: durationMs,
      sampleRate: hdr.sampleRate,
      channels: hdr.channels,
      waveformPeaks: peaks,
    );
  }

  /// Renders a trimmed, gain-adjusted, faded 16-bit PCM WAV segment to [outputPath].
  static Future<WavRenderOutput> renderSegment({
    required String inputPath,
    required String outputPath,
    required int startMs,
    required int endMs,
    int fadeInMs = 0,
    int fadeOutMs = 0,
    double gainDb = 0.0,
  }) async {
    final bytes = await File(inputPath).readAsBytes();
    final hdr = _parseHeader(bytes);
    final bd = ByteData.sublistView(bytes);
    final frameBytes = hdr.channels * 2;
    final totalFrames = hdr.dataByteLength ~/ frameBytes;

    final startFrame = ((startMs.clamp(0, 1 << 30) * hdr.sampleRate) / 1000.0)
        .round()
        .clamp(0, totalFrames);
    final rawEndFrame = endMs <= 0
        ? totalFrames
        : ((endMs * hdr.sampleRate) / 1000.0).round().clamp(0, totalFrames);
    final endFrame = math.max(startFrame, rawEndFrame);
    final outFrames = endFrame - startFrame;
    if (outFrames <= 0) {
      throw ArgumentError('Selected trim window produces an empty segment.');
    }

    final fadeInFramesRaw =
        ((fadeInMs.clamp(0, 60000) * hdr.sampleRate) / 1000.0).round();
    final fadeOutFramesRaw =
        ((fadeOutMs.clamp(0, 60000) * hdr.sampleRate) / 1000.0).round();

    var fadeInFrames = fadeInFramesRaw.clamp(0, outFrames);
    var fadeOutFrames = fadeOutFramesRaw.clamp(0, outFrames);
    if (fadeInFrames + fadeOutFrames > outFrames) {
      final scale = outFrames / (fadeInFrames + fadeOutFrames);
      fadeInFrames = (fadeInFrames * scale).floor();
      fadeOutFrames = outFrames - fadeInFrames;
    }

    final linearGain = math.pow(10.0, gainDb.clamp(-24.0, 24.0) / 20.0).toDouble();

    final outDataBytes = outFrames * frameBytes;
    final outTotalBytes = 44 + outDataBytes;
    final outBytes = Uint8List(outTotalBytes);
    final outBd = ByteData.sublistView(outBytes);

    // RIFF/WAVE 16-bit PCM header.
    outBytes.setRange(0, 4, 'RIFF'.codeUnits);
    outBd.setUint32(4, outTotalBytes - 8, Endian.little);
    outBytes.setRange(8, 12, 'WAVE'.codeUnits);
    outBytes.setRange(12, 16, 'fmt '.codeUnits);
    outBd.setUint32(16, 16, Endian.little);
    outBd.setUint16(20, 1, Endian.little); // PCM
    outBd.setUint16(22, hdr.channels, Endian.little);
    outBd.setUint32(24, hdr.sampleRate, Endian.little);
    outBd.setUint32(28, hdr.sampleRate * frameBytes, Endian.little);
    outBd.setUint16(32, frameBytes, Endian.little);
    outBd.setUint16(34, 16, Endian.little);
    outBytes.setRange(36, 40, 'data'.codeUnits);
    outBd.setUint32(40, outDataBytes, Endian.little);

    for (var i = 0; i < outFrames; i++) {
      var env = 1.0;
      if (fadeInFrames > 0 && i < fadeInFrames) {
        final t = i / fadeInFrames;
        env *= 0.5 - 0.5 * math.cos(math.pi * t);
      }
      if (fadeOutFrames > 0 && i >= outFrames - fadeOutFrames) {
        final t = (outFrames - 1 - i) / fadeOutFrames;
        env *= 0.5 - 0.5 * math.cos(math.pi * t);
      }

      final srcFrameOffset = hdr.dataOffset + (startFrame + i) * frameBytes;
      final dstFrameOffset = 44 + i * frameBytes;
      for (var ch = 0; ch < hdr.channels; ch++) {
        final rawSample = bd.getInt16(srcFrameOffset + ch * 2, Endian.little);
        final normalized = (rawSample / 32768.0) * linearGain * env;
        final limited = softLimit(normalized);
        final pcm = (limited * 32767.0).round().clamp(-32768, 32767);
        outBd.setInt16(dstFrameOffset + ch * 2, pcm, Endian.little);
      }
    }

    final outFile = File(outputPath);
    if (!await outFile.parent.exists()) {
      await outFile.parent.create(recursive: true);
    }
    await outFile.writeAsBytes(outBytes, flush: true);

    return WavRenderOutput(
      outputPath: outFile.path,
      durationMs: ((outFrames * 1000) / hdr.sampleRate).round(),
      fileSizeBytes: outTotalBytes,
      mimeType: 'audio/wav',
    );
  }

  /// Smooth soft-clipping limiter above `0.92` full-scale to prevent harsh
  /// integer wrap/clipping when boosting gain.
  static double softLimit(double x) {
    const threshold = 0.92;
    final absX = x.abs();
    if (absX <= threshold) return x;
    final excess = (absX - threshold) / (1.0 - threshold);
    final compressed = threshold + (1.0 - threshold) * _tanh(excess);
    return x.isNegative ? -compressed : compressed;
  }

  static double _tanh(double x) {
    if (x > 10.0) return 1.0;
    if (x < -10.0) return -1.0;
    final e2x = math.exp(2.0 * x);
    return (e2x - 1.0) / (e2x + 1.0);
  }
}
