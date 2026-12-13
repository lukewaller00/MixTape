import 'dart:io';

import 'package:burn_transport/burn_transport.dart';
import 'package:flutter/services.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../../core/storage/library_storage.dart';
import 'wav_dsp_engine.dart';

const _uuid = Uuid();

/// Waveform analysis snapshot returned by [AudioStudioService.analyzeFile].
@immutable
class StudioAudioAnalysis {
  const StudioAudioAnalysis({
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

/// One segment definition for trimming or multi-track splitting.
@immutable
class StudioSegmentSpec {
  const StudioSegmentSpec({
    required this.title,
    required this.fileNameStem,
    required this.startMs,
    required this.endMs,
    this.fadeInMs = 0,
    this.fadeOutMs = 0,
    this.gainDb = 0.0,
  });

  final String title;
  final String fileNameStem;
  final int startMs;
  final int endMs;
  final int fadeInMs;
  final int fadeOutMs;
  final double gainDb;
}

/// Output clip produced by [AudioStudioService] ready to be added to a Custom Album.
@immutable
class SplicedClipResult {
  const SplicedClipResult({
    required this.filePath,
    required this.title,
    required this.suggestedFileName,
    required this.durationMs,
    required this.fileSizeBytes,
    required this.mimeType,
  });

  final String filePath;
  final String title;
  final String suggestedFileName;
  final int durationMs;
  final int fileSizeBytes;
  final String mimeType;
}

/// Coordinates waveform extraction, audio splicing/splitting, dB gain,
/// cosine fades, and format conversion (`m4a` AAC or `wav` 16-bit PCM).
class AudioStudioService {
  AudioStudioService({
    required this.storage,
    this.transportClient,
  });

  final LibraryStorage storage;
  final BurnTransportClient? transportClient;

  Future<StudioAudioAnalysis> analyzeFile(
    String filePath, {
    int bucketCount = 120,
  }) async {
    final ext = p.extension(filePath).toLowerCase();
    final transport = transportClient;
    if (transport != null && (Platform.isAndroid || Platform.isIOS)) {
      try {
        final res = await transport.analyzeAudioFile(filePath, bucketCount);
        return StudioAudioAnalysis(
          durationMs: res.durationMs,
          sampleRate: res.sampleRate,
          channels: res.channels,
          waveformPeaks: res.waveformPeaks,
        );
      } on MissingPluginException {
        // Fall through to pure-Dart WAV analyzer in unit/desktop tests.
      }
    }

    if (ext == '.wav') {
      final wav = await WavDspEngine.analyzeWavFile(
        File(filePath),
        bucketCount: bucketCount,
      );
      return StudioAudioAnalysis(
        durationMs: wav.durationMs,
        sampleRate: wav.sampleRate,
        channels: wav.channels,
        waveformPeaks: wav.waveformPeaks,
      );
    }

    throw UnsupportedError(
      'Native codec pipeline required to analyze $ext files outside Android/iOS.',
    );
  }

  /// Renders one or more [segments] from [inputPath] into staged clips under
  /// `incoming/splicer-<uuid>/` ready for a Custom Album.
  Future<List<SplicedClipResult>> renderSegments({
    required String inputPath,
    required List<StudioSegmentSpec> segments,
    String outputFormat = 'm4a',
    int bitrateKbps = 192,
  }) async {
    if (segments.isEmpty) {
      throw ArgumentError.value(segments, 'segments', 'must not be empty');
    }

    final safeFormat = outputFormat.toLowerCase() == 'wav' ? 'wav' : 'm4a';
    final sessionId = 'splicer-${_uuid.v4()}';
    final dir = await storage.createStagingDir(sessionId);
    final results = <SplicedClipResult>[];

    for (var i = 0; i < segments.length; i++) {
      final seg = segments[i];
      final cleanStem = _sanitizeStem(
        seg.fileNameStem.trim().isEmpty ? seg.title : seg.fileNameStem,
        fallback: 'clip_${i + 1}',
      );
      final outName = '${(i + 1).toString().padLeft(2, '0')}_$cleanStem.$safeFormat';
      final outPath = p.join(dir.path, 'tracks', outName);

      final rendered = await _renderSingleSegment(
        inputPath: inputPath,
        outputPath: outPath,
        startMs: seg.startMs,
        endMs: seg.endMs,
        fadeInMs: seg.fadeInMs,
        fadeOutMs: seg.fadeOutMs,
        gainDb: seg.gainDb,
        outputFormat: safeFormat,
        bitrateKbps: bitrateKbps,
      );

      results.add(
        SplicedClipResult(
          filePath: rendered.outputPath,
          title: seg.title.trim().isEmpty ? 'Clip ${i + 1}' : seg.title.trim(),
          suggestedFileName: outName,
          durationMs: rendered.durationMs,
          fileSizeBytes: rendered.fileSizeBytes,
          mimeType: rendered.mimeType,
        ),
      );
    }

    return results;
  }

  Future<({String outputPath, int durationMs, int fileSizeBytes, String mimeType})>
      _renderSingleSegment({
    required String inputPath,
    required String outputPath,
    required int startMs,
    required int endMs,
    required int fadeInMs,
    required int fadeOutMs,
    required double gainDb,
    required String outputFormat,
    required int bitrateKbps,
  }) async {
    final transport = transportClient;
    if (transport != null && (Platform.isAndroid || Platform.isIOS)) {
      try {
        final res = await transport.renderAudioSegment(
          AudioRenderSegmentRequest(
            inputPath: inputPath,
            outputPath: outputPath,
            startMs: startMs,
            endMs: endMs,
            fadeInMs: fadeInMs,
            fadeOutMs: fadeOutMs,
            gainDb: gainDb,
            outputFormat: outputFormat,
            bitrateKbps: bitrateKbps,
          ),
        );
        return (
          outputPath: res.outputPath,
          durationMs: res.durationMs,
          fileSizeBytes: res.fileSizeBytes,
          mimeType: res.mimeType,
        );
      } on MissingPluginException {
        // Fall through to pure-Dart WAV DSP if running headless.
      }
    }

    if (p.extension(inputPath).toLowerCase() == '.wav') {
      final wavOutPath = outputFormat == 'wav'
          ? outputPath
          : '${p.withoutExtension(outputPath)}.wav';
      final res = await WavDspEngine.renderSegment(
        inputPath: inputPath,
        outputPath: wavOutPath,
        startMs: startMs,
        endMs: endMs,
        fadeInMs: fadeInMs,
        fadeOutMs: fadeOutMs,
        gainDb: gainDb,
      );
      return (
        outputPath: res.outputPath,
        durationMs: res.durationMs,
        fileSizeBytes: res.fileSizeBytes,
        mimeType: res.mimeType,
      );
    }

    throw UnsupportedError(
      'Native codec pipeline required to render $inputPath outside Android/iOS.',
    );
  }

  static String _sanitizeStem(String raw, {required String fallback}) {
    final slug = raw
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9_-]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    if (slug.isEmpty) return fallback;
    return slug.length > 48 ? slug.substring(0, 48) : slug;
  }
}
