import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path/path.dart' as p;

import '../../../app/providers.dart';
import '../../../app/router.dart';
import '../../../core/audio/audio_codec_policy.dart';
import '../../../core/theme/theme.dart';
import '../data/audio_studio_service.dart';

/// Arguments passed when opening [AudioSplicerScreen].
class AudioSplicerRouteArgs {
  const AudioSplicerRouteArgs({
    this.initialFilePath,
    this.returnClipsToCaller = false,
    this.initialStartMs,
    this.initialEndMs,
    this.initialSplitPointsMs = const [],
    this.initialTitle,
  });

  final String? initialFilePath;
  final bool returnClipsToCaller;
  final int? initialStartMs;
  final int? initialEndMs;
  final List<int> initialSplitPointsMs;
  final String? initialTitle;
}

/// Interactive waveform Audio Splicer with trim handles, multi-track split
/// markers, cosine fade-in / fade-out, dB gain, audition preview, and export
/// to `.m4a` (AAC) or `.wav` (16-bit PCM).
class AudioSplicerScreen extends ConsumerStatefulWidget {
  const AudioSplicerScreen({
    super.key,
    this.initialFilePath,
    this.returnClipsToCaller = false,
    this.initialStartMs,
    this.initialEndMs,
    this.initialSplitPointsMs = const [],
    this.initialTitle,
  });

  final String? initialFilePath;
  final bool returnClipsToCaller;
  final int? initialStartMs;
  final int? initialEndMs;
  final List<int> initialSplitPointsMs;
  final String? initialTitle;

  @override
  ConsumerState<AudioSplicerScreen> createState() => _AudioSplicerScreenState();
}

class _AudioSplicerScreenState extends ConsumerState<AudioSplicerScreen> {
  final _titleController = TextEditingController();
  final _fileStemController = TextEditingController();

  AudioPlayer? _previewPlayer;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<PlayerState>? _playerStateSub;

  String? _filePath;
  StudioAudioAnalysis? _analysis;
  bool _isAnalyzing = false;
  bool _isRendering = false;
  bool _isPreviewPlaying = false;
  String? _error;

  double _startMs = 0;
  double _endMs = 0;
  double _playheadMs = 0;
  double _fadeInSec = 0.0;
  double _fadeOutSec = 0.0;
  double _gainDb = 0.0;
  String _outputFormat = 'm4a';

  /// Optional interior split timestamps (ms) between `_startMs` and `_endMs`
  /// when slicing one long audio file into multiple tracks.
  final List<int> _splitPointsMs = [];

  bool _appliedInitialRange = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialFilePath != null &&
        widget.initialFilePath!.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _loadAudioFile(widget.initialFilePath!, isInitialLoad: true);
      });
    }
  }

  @override
  void dispose() {
    _posSub?.cancel();
    _playerStateSub?.cancel();
    _previewPlayer?.dispose();
    _titleController.dispose();
    _fileStemController.dispose();
    super.dispose();
  }

  Future<void> _pickAudioFile() async {
    final result = Platform.isAndroid
        ? await FilePicker.platform.pickFiles(
            allowMultiple: false,
            type: FileType.audio,
          )
        : await FilePicker.platform.pickFiles(
            allowMultiple: false,
            type: FileType.custom,
            allowedExtensions: kAllowedAudioExtensions.keys.toList(),
          );
    final path = result?.files.singleOrNull?.path;
    if (path != null && path.isNotEmpty) {
      await _loadAudioFile(path);
    }
  }

  Future<void> _loadAudioFile(String path, {bool isInitialLoad = false}) async {
    await _stopPreview();
    setState(() {
      _filePath = path;
      _analysis = null;
      _isAnalyzing = true;
      _error = null;
      _splitPointsMs.clear();
    });

    final stem = p.basenameWithoutExtension(path);
    final presetTitle =
        isInitialLoad && (widget.initialTitle?.trim().isNotEmpty ?? false)
            ? widget.initialTitle!.trim()
            : stem
                .replaceAll(RegExp(r'[_-]+'), ' ')
                .replaceAll(RegExp(r'\s+'), ' ')
                .trim();
    _titleController.text = presetTitle;
    _fileStemController.text = stem;

    try {
      final studio = ref.read(audioStudioServiceProvider);
      final analysis = await studio.analyzeFile(path, bucketCount: 96);
      if (!mounted) return;
      final dur = math.max(1000, analysis.durationMs).toDouble();
      double start = 0;
      double end = dur;
      final presetSplits = <int>[];
      if (isInitialLoad && !_appliedInitialRange) {
        _appliedInitialRange = true;
        if (widget.initialStartMs != null) {
          start = widget.initialStartMs!.toDouble().clamp(0.0, dur - 500.0);
        }
        if (widget.initialEndMs != null) {
          end = widget.initialEndMs!.toDouble().clamp(start + 500.0, dur);
        }
        for (final pt in widget.initialSplitPointsMs) {
          if (pt > start + 250 && pt < end - 250) {
            presetSplits.add(pt);
          }
        }
        presetSplits.sort();
      }
      setState(() {
        _analysis = analysis;
        _startMs = start;
        _endMs = end;
        _playheadMs = start;
        _splitPointsMs
          ..clear()
          ..addAll(presetSplits);
        _isAnalyzing = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isAnalyzing = false;
        _error = 'Could not analyze audio: $e';
      });
    }
  }

  Future<void> _togglePreview() async {
    final path = _filePath;
    if (path == null) return;

    if (_isPreviewPlaying) {
      await _stopPreview();
      return;
    }

    try {
      _previewPlayer ??= AudioPlayer();
      final player = _previewPlayer!;
      await _posSub?.cancel();
      await _playerStateSub?.cancel();

      await player.setFilePath(path);
      final gainFactor = math.pow(10.0, _gainDb / 20.0).clamp(0.1, 1.5).toDouble();
      await player.setVolume(gainFactor.clamp(0.0, 1.0));
      await player.seek(Duration(milliseconds: _startMs.round()));

      _posSub = player.positionStream.listen((pos) {
        if (!mounted) return;
        final ms = pos.inMilliseconds.toDouble();
        setState(() => _playheadMs = ms);
        if (ms >= _endMs) {
          unawaited(_stopPreview());
        }
      });
      _playerStateSub = player.playerStateStream.listen((st) {
        if (!mounted) return;
        if (st.processingState == ProcessingState.completed) {
          unawaited(_stopPreview());
        }
      });

      setState(() => _isPreviewPlaying = true);
      unawaited(player.play());
    } catch (e) {
      if (mounted) {
        setState(() {
          _isPreviewPlaying = false;
          _error = 'Preview unavailable: $e';
        });
      }
    }
  }

  Future<void> _stopPreview() async {
    try {
      await _previewPlayer?.pause();
    } catch (_) {}
    if (mounted) {
      setState(() => _isPreviewPlaying = false);
    }
  }

  void _addSplitAtPlayhead() {
    final candidate = _playheadMs.round();
    if (candidate <= _startMs.round() + 250 ||
        candidate >= _endMs.round() - 250) {
      setState(() {
        _error = 'Move the playhead inside the trim window to add a split point.';
      });
      return;
    }
    if (_splitPointsMs.any((pt) => (pt - candidate).abs() < 400)) return;
    setState(() {
      _error = null;
      _splitPointsMs.add(candidate);
      _splitPointsMs.sort();
    });
  }

  List<StudioSegmentSpec> _buildSegmentSpecs() {
    final baseTitle = _titleController.text.trim().isEmpty
        ? 'Spliced Track'
        : _titleController.text.trim();
    final baseStem = _fileStemController.text.trim().isEmpty
        ? baseTitle
        : _fileStemController.text.trim();

    final start = _startMs.round();
    final end = _endMs.round();
    final points = <int>[
      start,
      ..._splitPointsMs.where((pt) => pt > start && pt < end),
      end,
    ];

    final specs = <StudioSegmentSpec>[];
    for (var i = 0; i < points.length - 1; i++) {
      final segTitle =
          points.length == 2 ? baseTitle : '$baseTitle (Part ${i + 1})';
      final segStem =
          points.length == 2 ? baseStem : '${baseStem}_part_${i + 1}';
      specs.add(
        StudioSegmentSpec(
          title: segTitle,
          fileNameStem: segStem,
          startMs: points[i],
          endMs: points[i + 1],
          fadeInMs: (_fadeInSec * 1000).round(),
          fadeOutMs: (_fadeOutSec * 1000).round(),
          gainDb: _gainDb,
        ),
      );
    }
    return specs;
  }

  Future<void> _exportClips() async {
    final path = _filePath;
    if (path == null || _analysis == null) return;
    await _stopPreview();

    setState(() {
      _isRendering = true;
      _error = null;
    });

    try {
      final studio = ref.read(audioStudioServiceProvider);
      final clips = await studio.renderSegments(
        inputPath: path,
        segments: _buildSegmentSpecs(),
        outputFormat: _outputFormat,
      );
      if (!mounted) return;

      if (widget.returnClipsToCaller) {
        context.pop(clips);
      } else {
        context.pushReplacement(
          BurnRoutes.customAlbumCreator,
          extra: clips.map((c) => c.filePath).toList(),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isRendering = false;
        _error = 'Export failed: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final durationMs = (_analysis?.durationMs ?? 0).toDouble();
    final segmentCount = _splitPointsMs.length + 1;
    final pageMargin = BurnBreakpoints.pageMargin(context);
    final bottomSafe = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      backgroundColor: BurnColors.cabinetBg,
      appBar: AppBar(
        title: Text(
          'AUDIO SPLICER & FX',
          style: BurnTextStyles.rackLabel.copyWith(
            fontSize: 12,
            color: BurnColors.textPrimary,
          ),
        ),
        actions: [
          if (_analysis != null)
            Padding(
              padding: const EdgeInsets.only(right: BurnSpace.s150),
              child: FilledButton(
                key: const Key('splicer_export_btn'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(
                    BurnTouch.minTarget,
                    BurnTouch.minTarget,
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: BurnSpace.s200,
                    vertical: BurnSpace.s100,
                  ),
                  shape: const StadiumBorder(),
                ),
                onPressed: _isRendering ? null : _exportClips,
                child: _isRendering
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(
                        segmentCount > 1
                            ? 'Export $segmentCount Clips'
                            : 'Export Clip',
                      ),
              ),
            ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints:
              const BoxConstraints(maxWidth: BurnLayout.readingMaxWidth),
          child: ListView(
            padding: EdgeInsets.fromLTRB(
              pageMargin,
              BurnSpace.s150,
              pageMargin,
              BurnSpace.s400 + bottomSafe,
            ),
            children: [
              OutlinedButton.icon(
                key: const Key('splicer_pick_file_btn'),
                onPressed: (_isAnalyzing || _isRendering) ? null : _pickAudioFile,
                icon: const Icon(Icons.audio_file_rounded, size: 18),
                label: Text(
                  _filePath == null
                      ? 'Select Downloaded Audio File'
                      : 'Source: ${p.basename(_filePath!)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (_isAnalyzing) ...[
                const SizedBox(height: BurnSpace.s400),
                const Center(
                  child: Column(
                    children: [
                      CircularProgressIndicator(color: BurnColors.laserAmber),
                      SizedBox(height: BurnSpace.s150),
                      Text('Decoding waveform envelope…'),
                    ],
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: BurnSpace.s150),
                Text(
                  _error!,
                  style: const TextStyle(
                    color: BurnColors.statusError,
                    fontSize: 12,
                  ),
                ),
              ],
              if (_analysis != null) ...[
                const SizedBox(height: BurnSpace.s200),
                // Waveform Timeline
                Container(
                  height: 136,
                  padding: const EdgeInsets.all(BurnSpace.s150),
                  decoration: BoxDecoration(
                    color: BurnColors.cabinetSurface,
                    borderRadius: BorderRadius.circular(BurnRadius.md),
                  ),
                  child: LayoutBuilder(
                    builder: (context, constraints) => GestureDetector(
                      onTapDown: (details) {
                        if (durationMs <= 0) return;
                        final frac =
                            (details.localPosition.dx / constraints.maxWidth)
                                .clamp(0.0, 1.0);
                        setState(() => _playheadMs = frac * durationMs);
                      },
                      child: CustomPaint(
                        size: Size(constraints.maxWidth, constraints.maxHeight),
                        painter: _WaveformPainter(
                          peaks: _analysis!.waveformPeaks,
                          durationMs: durationMs,
                          startMs: _startMs,
                          endMs: _endMs,
                          playheadMs: _playheadMs,
                          splitPointsMs: _splitPointsMs,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: BurnSpace.s100),
                // Trim Range Slider aligned cleanly with IN / CLIP / OUT readouts
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    overlayShape: const RoundSliderOverlayShape(
                      overlayRadius: 14,
                    ),
                    activeTrackColor: BurnColors.laserAmber,
                    inactiveTrackColor: BurnColors.cabinetBorder,
                  ),
                  child: RangeSlider(
                    key: const Key('splicer_trim_slider'),
                    values: RangeValues(
                      _startMs.clamp(0, durationMs),
                      _endMs.clamp(0, durationMs),
                    ),
                    min: 0,
                    max: math.max(1000, durationMs),
                    onChanged: (values) {
                      if (values.end - values.start < 500) return;
                      setState(() {
                        _startMs = values.start;
                        _endMs = values.end;
                        if (_playheadMs < _startMs) _playheadMs = _startMs;
                        if (_playheadMs > _endMs) _playheadMs = _endMs;
                      });
                    },
                  ),
                ),
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: BurnSpace.s150),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'IN ${formatDuration(Duration(milliseconds: _startMs.round()))}',
                        style: BurnTextStyles.deckReadoutMuted,
                      ),
                      Text(
                        'CLIP ${formatDuration(Duration(milliseconds: (_endMs - _startMs).round()))}',
                        style: BurnTextStyles.deckReadout.copyWith(
                          color: BurnColors.laserCyan,
                        ),
                      ),
                      Text(
                        'OUT ${formatDuration(Duration(milliseconds: _endMs.round()))}',
                        style: BurnTextStyles.deckReadoutMuted,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: BurnSpace.s200),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.tonalIcon(
                        key: const Key('splicer_preview_btn'),
                        onPressed: _togglePreview,
                        icon: Icon(
                          _isPreviewPlaying
                              ? Icons.stop_rounded
                              : Icons.play_arrow_rounded,
                        ),
                        label: Text(
                          _isPreviewPlaying ? 'Stop Preview' : 'Preview Trim',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    const SizedBox(width: BurnSpace.s150),
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const Key('splicer_add_split_btn'),
                        onPressed: _addSplitAtPlayhead,
                        icon: const Icon(Icons.call_split_rounded, size: 18),
                        label: const Text(
                          'Split at Playhead',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                ),
                if (_splitPointsMs.isNotEmpty) ...[
                  const SizedBox(height: BurnSpace.s150),
                  Wrap(
                    spacing: BurnSpace.s100,
                    runSpacing: BurnSpace.s075,
                    children: [
                      for (var i = 0; i < _splitPointsMs.length; i++)
                        InputChip(
                          label: Text(
                            'Split ${formatDuration(Duration(milliseconds: _splitPointsMs[i]))}',
                          ),
                          onDeleted: () =>
                              setState(() => _splitPointsMs.removeAt(i)),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: BurnSpace.s300),
                const Text('AUDIO EFFECTS', style: BurnTextStyles.rackLabel),
                const SizedBox(height: BurnSpace.s100),
                Container(
                  padding: const EdgeInsets.fromLTRB(
                    BurnSpace.s200,
                    BurnSpace.s200,
                    BurnSpace.s200,
                    BurnSpace.s100,
                  ),
                  decoration: BoxDecoration(
                    color: BurnColors.cabinetSurface,
                    borderRadius: BorderRadius.circular(BurnRadius.md),
                  ),
                  child: Column(
                    children: [
                      _EffectSliderRow(
                        key: const Key('splicer_fade_in_slider'),
                        label: 'Fade In',
                        valueLabel: '${_fadeInSec.toStringAsFixed(1)} s',
                        value: _fadeInSec,
                        min: 0,
                        max: 10,
                        onChanged: (v) => setState(() => _fadeInSec = v),
                      ),
                      const SizedBox(height: BurnSpace.s100),
                      _EffectSliderRow(
                        key: const Key('splicer_fade_out_slider'),
                        label: 'Fade Out',
                        valueLabel: '${_fadeOutSec.toStringAsFixed(1)} s',
                        value: _fadeOutSec,
                        min: 0,
                        max: 10,
                        onChanged: (v) => setState(() => _fadeOutSec = v),
                      ),
                      const SizedBox(height: BurnSpace.s100),
                      _EffectSliderRow(
                        key: const Key('splicer_gain_slider'),
                        label: 'Gain (Soft Limiter)',
                        valueLabel:
                            '${_gainDb >= 0 ? '+' : ''}${_gainDb.toStringAsFixed(1)} dB',
                        value: _gainDb,
                        min: -12,
                        max: 12,
                        onChanged: (v) => setState(() => _gainDb = v),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: BurnSpace.s300),
                const Text('OUTPUT FORMAT', style: BurnTextStyles.rackLabel),
                const SizedBox(height: BurnSpace.s100),
                SegmentedButton<String>(
                  key: const Key('splicer_format_toggle'),
                  segments: const [
                    ButtonSegment(value: 'm4a', label: Text('M4A (AAC 192k)')),
                    ButtonSegment(
                      value: 'wav',
                      label: Text('WAV (16-bit PCM)'),
                    ),
                  ],
                  selected: {_outputFormat},
                  onSelectionChanged: (sel) {
                    setState(() => _outputFormat = sel.first);
                  },
                ),
                const SizedBox(height: BurnSpace.s200),
                TextField(
                  key: const Key('splicer_title_field'),
                  controller: _titleController,
                  decoration: const InputDecoration(
                    labelText: 'Export Track Title',
                  ),
                ),
                const SizedBox(height: BurnSpace.s150),
                TextField(
                  key: const Key('splicer_filename_field'),
                  controller: _fileStemController,
                  decoration: InputDecoration(
                    labelText: 'Export File Name',
                    suffixText: '.$_outputFormat',
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _EffectSliderRow extends StatelessWidget {
  const _EffectSliderRow({
    super.key,
    required this.label,
    required this.valueLabel,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final String label;
  final String valueLabel;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
            Text(valueLabel, style: BurnTextStyles.deckReadoutMuted),
          ],
        ),
        Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          activeColor: BurnColors.laserCyan,
          onChanged: onChanged,
        ),
      ],
    );
  }
}

class _WaveformPainter extends CustomPainter {
  const _WaveformPainter({
    required this.peaks,
    required this.durationMs,
    required this.startMs,
    required this.endMs,
    required this.playheadMs,
    required this.splitPointsMs,
  });

  final List<double> peaks;
  final double durationMs;
  final double startMs;
  final double endMs;
  final double playheadMs;
  final List<int> splitPointsMs;

  @override
  void paint(Canvas canvas, Size size) {
    if (peaks.isEmpty || durationMs <= 0) return;

    final startX = (startMs / durationMs).clamp(0.0, 1.0) * size.width;
    final endX = (endMs / durationMs).clamp(0.0, 1.0) * size.width;

    // Highlight active trim window.
    canvas.drawRect(
      Rect.fromLTRB(startX, 0, endX, size.height),
      Paint()..color = BurnColors.laserAmber.withValues(alpha: 0.11),
    );

    final barWidth = math.max(1.5, size.width / peaks.length - 1.5);
    final midY = size.height / 2;

    for (var i = 0; i < peaks.length; i++) {
      final x = (i + 0.5) * (size.width / peaks.length);
      final inRange = x >= startX && x <= endX;
      final barH = math.max(4.0, peaks[i].clamp(0.0, 1.0) * (size.height - 12));
      final paint = Paint()
        ..color = inRange ? BurnColors.laserAmber : BurnColors.textMuted
        ..strokeWidth = barWidth
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(
        Offset(x, midY - barH / 2),
        Offset(x, midY + barH / 2),
        paint,
      );
    }

    // Split markers.
    final splitPaint = Paint()
      ..color = BurnColors.cdPrismViolet
      ..strokeWidth = 2;
    for (final pt in splitPointsMs) {
      final sx = (pt / durationMs).clamp(0.0, 1.0) * size.width;
      canvas.drawLine(Offset(sx, 0), Offset(sx, size.height), splitPaint);
    }

    // Playhead.
    final px = (playheadMs / durationMs).clamp(0.0, 1.0) * size.width;
    canvas.drawLine(
      Offset(px, 0),
      Offset(px, size.height),
      Paint()
        ..color = BurnColors.laserCyan
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(covariant _WaveformPainter oldDelegate) =>
      oldDelegate.startMs != startMs ||
      oldDelegate.endMs != endMs ||
      oldDelegate.playheadMs != playheadMs ||
      oldDelegate.peaks != peaks ||
      oldDelegate.splitPointsMs.length != splitPointsMs.length;
}
