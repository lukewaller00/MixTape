import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/models/library_models.dart';
import '../../../core/theme/theme.dart';
import '../domain/lyrics_models.dart';

/// Modal bottom sheet allowing the user to download, view, edit, re-sync
/// (track-level offset + per-line timestamps), and pin a start/end lyric range
/// to jump directly into the Audio Splicer to edit the song.
class LyricsEditorSheet extends StatefulWidget {
  const LyricsEditorSheet({
    super.key,
    required this.track,
    required this.album,
    required this.onSave,
    this.initialLyrics,
    this.currentPlaybackPosition = Duration.zero,
    this.onDownload,
    this.onDelete,
    this.onEditSongFromLyrics,
    this.initialStartLineIndex,
    this.initialEndLineIndex,
  });

  final Track track;
  final Album album;
  final TrackLyrics? initialLyrics;
  final Duration currentPlaybackPosition;
  final Future<void> Function(TrackLyrics lyrics) onSave;
  final Future<TrackLyrics?> Function()? onDownload;
  final Future<void> Function()? onDelete;
  final void Function(int startMs, int endMs, List<int> splitPointsMs)?
      onEditSongFromLyrics;
  final int? initialStartLineIndex;
  final int? initialEndLineIndex;

  @override
  State<LyricsEditorSheet> createState() => _LyricsEditorSheetState();
}

class _LyricsEditorSheetState extends State<LyricsEditorSheet>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  late final TextEditingController _rawController;

  late List<LyricLine> _lines;
  late int _offsetMs;
  String? _source;
  bool _isDownloading = false;
  bool _isSaving = false;
  String? _statusMessage;
  int? _startLineIndex;
  int? _endLineIndex;
  int _lastTabIndex = 0;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _tabController.addListener(_handleTabChanged);

    final init = widget.initialLyrics;
    _lines = List<LyricLine>.from(init?.lines ?? const []);
    _offsetMs = init?.offsetMs ?? 0;
    _source = init?.source;
    _rawController = TextEditingController(text: _buildWorkingLyrics().toLrcString());

    if (widget.initialStartLineIndex != null &&
        widget.initialStartLineIndex! >= 0 &&
        widget.initialStartLineIndex! < _lines.length) {
      _startLineIndex = widget.initialStartLineIndex;
    }
    if (widget.initialEndLineIndex != null &&
        widget.initialEndLineIndex! >= 0 &&
        widget.initialEndLineIndex! < _lines.length) {
      _endLineIndex = widget.initialEndLineIndex;
    }
  }

  @override
  void dispose() {
    _tabController
      ..removeListener(_handleTabChanged)
      ..dispose();
    _rawController.dispose();
    super.dispose();
  }

  void _handleTabChanged() {
    if (_tabController.indexIsChanging) return;
    final next = _tabController.index;
    if (next == _lastTabIndex) return;
    if (_lastTabIndex == 0 && next == 1) {
      // Sync structured lines -> Raw LRC text
      _rawController.text = _buildWorkingLyrics().toLrcString();
    } else if (_lastTabIndex == 1 && next == 0) {
      // Parse Raw LRC text -> structured lines
      _syncFromRawText();
    }
    _lastTabIndex = next;
    setState(() {});
  }

  void _syncFromRawText() {
    final parsed = TrackLyrics.parseLrc(
      trackId: widget.track.id,
      albumId: widget.album.id,
      rawLrc: _rawController.text,
      source: _source ?? 'manual',
    );
    _lines = List<LyricLine>.from(parsed.lines);
    _offsetMs = parsed.offsetMs;
    if (_startLineIndex != null && _startLineIndex! >= _lines.length) {
      _startLineIndex = null;
    }
    if (_endLineIndex != null && _endLineIndex! >= _lines.length) {
      _endLineIndex = null;
    }
  }

  TrackLyrics _buildWorkingLyrics() {
    return TrackLyrics(
      trackId: widget.track.id,
      albumId: widget.album.id,
      lines: List<LyricLine>.unmodifiable(_lines),
      offsetMs: _offsetMs,
      source: _source ?? 'manual',
      updatedAt: DateTime.now().toUtc(),
    );
  }

  void _adjustGlobalOffset(int deltaMs) {
    BurnHaptics.tap();
    setState(() {
      _offsetMs = (_offsetMs + deltaMs).clamp(-60000, 60000);
      _statusMessage = null;
    });
    _rawController.text = _buildWorkingLyrics().toLrcString();
  }

  void _adjustLineTimestamp(int index, int deltaMs) {
    final line = _lines[index];
    final current = line.timestampMs ??
        widget.currentPlaybackPosition.inMilliseconds.clamp(0, 86400000);
    setState(() {
      _lines[index] = line.copyWith(
        timestampMs: (current + deltaMs).clamp(0, 86400000),
      );
      _source = 'manual';
    });
  }

  void _stampLineAtPlayhead(int index) {
    BurnHaptics.tap();
    final rawTs =
        (widget.currentPlaybackPosition.inMilliseconds - _offsetMs).clamp(0, 86400000);
    setState(() {
      _lines[index] = _lines[index].copyWith(timestampMs: rawTs);
      _source = 'manual';
    });
  }

  Future<void> _editLineText(int index) async {
    final controller = TextEditingController(text: _lines[index].text);
    final updated = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Edit Lyric Line'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 3,
          minLines: 1,
          decoration: const InputDecoration(hintText: 'Lyric text'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('__DELETE__'),
            child: const Text(
              'Remove',
              style: TextStyle(color: BurnColors.statusError),
            ),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: const Text('Update'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (!mounted || updated == null) return;
    setState(() {
      if (updated == '__DELETE__') {
        _lines.removeAt(index);
        if (_startLineIndex == index) {
          _startLineIndex = null;
        } else if (_startLineIndex != null && _startLineIndex! > index) {
          _startLineIndex = _startLineIndex! - 1;
        }
        if (_endLineIndex == index) {
          _endLineIndex = null;
        } else if (_endLineIndex != null && _endLineIndex! > index) {
          _endLineIndex = _endLineIndex! - 1;
        }
      } else {
        _lines[index] = _lines[index].copyWith(text: updated);
      }
      _source = 'manual';
    });
  }

  void _addLine() {
    BurnHaptics.tap();
    final ts = _lines.any((l) => l.timestampMs != null)
        ? (widget.currentPlaybackPosition.inMilliseconds - _offsetMs)
            .clamp(0, 86400000)
        : null;
    setState(() {
      _lines.add(LyricLine(timestampMs: ts, text: 'New lyric line'));
      _source = 'manual';
    });
  }

  Future<void> _downloadLyrics() async {
    final handler = widget.onDownload;
    if (handler == null || _isDownloading) return;
    setState(() {
      _isDownloading = true;
      _statusMessage = null;
    });
    try {
      final fetched = await handler();
      if (!mounted) return;
      if (fetched == null || fetched.isEmpty) {
        setState(() {
          _isDownloading = false;
          _statusMessage = 'No matching lyrics found on LRCLIB.';
        });
        return;
      }
      setState(() {
        _lines = List<LyricLine>.from(fetched.lines);
        _offsetMs = fetched.offsetMs;
        _source = fetched.source ?? 'lrclib';
        _rawController.text = fetched.toLrcString();
        _startLineIndex = null;
        _endLineIndex = null;
        _isDownloading = false;
        _statusMessage = fetched.isSynced
            ? 'Downloaded ${fetched.lines.length} synced lines.'
            : 'Downloaded ${fetched.lines.length} plain lines.';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isDownloading = false;
        _statusMessage = 'Download failed: $e';
      });
    }
  }

  Future<void> _clearLyrics() async {
    unawaited(BurnHaptics.tap());
    setState(() {
      _lines.clear();
      _offsetMs = 0;
      _startLineIndex = null;
      _endLineIndex = null;
      _rawController.clear();
      _statusMessage = 'Cleared working lyrics. Tap Save to remove stored file.';
    });
  }

  Future<void> _save() async {
    if (_isSaving) return;
    if (_tabController.index == 1) {
      _syncFromRawText();
    }
    setState(() => _isSaving = true);
    try {
      final working = _buildWorkingLyrics();
      await widget.onSave(working);
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _statusMessage = 'Could not save lyrics: $e';
        });
      }
    }
  }

  ({int startMs, int endMs})? _resolvedSplicerRange() {
    if (_tabController.index == 1) return null;
    final startIdx = _startLineIndex;
    if (startIdx == null || startIdx < 0 || startIdx >= _lines.length) {
      return null;
    }
    final startTs = _lines[startIdx].effectiveTimestampMs(_offsetMs);
    if (startTs == null) return null;

    int? endTs;
    final endIdx = _endLineIndex;
    if (endIdx != null && endIdx >= 0 && endIdx < _lines.length) {
      endTs = _lines[endIdx].effectiveTimestampMs(_offsetMs);
    } else if (startIdx + 1 < _lines.length) {
      endTs = _lines[startIdx + 1].effectiveTimestampMs(_offsetMs);
    }
    endTs ??= widget.track.durationMs > 0
        ? widget.track.durationMs
        : startTs + 15000;

    if (endTs <= startTs + 500) {
      return null;
    }
    return (startMs: startTs, endMs: endTs);
  }

  String _formatOffsetLabel(int ms) {
    final sec = ms / 1000.0;
    final prefix = sec > 0 ? '+' : '';
    return '$prefix${sec.toStringAsFixed(1)}s';
  }

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.sizeOf(context).height * 0.90;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final range = _resolvedSplicerRange();

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(
                BurnSpace.s250,
                BurnSpace.s100,
                BurnSpace.s150,
                BurnSpace.s100,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'LYRICS & SONG EDITOR',
                          style: BurnTextStyles.rackLabel,
                        ),
                        const SizedBox(height: BurnSpace.s050),
                        Text(
                          widget.track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        Text(
                          widget.album.artistName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(false),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            // Tab bar
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: BurnSpace.s250),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: BurnColors.cabinetSurface,
                  borderRadius: BorderRadius.circular(BurnRadius.sm),
                ),
                child: TabBar(
                  controller: _tabController,
                  indicatorSize: TabBarIndicatorSize.tab,
                  dividerColor: Colors.transparent,
                  indicator: BoxDecoration(
                    color: BurnColors.cabinetSurfaceAlt,
                    borderRadius: BorderRadius.circular(BurnRadius.sm),
                  ),
                  labelColor: BurnColors.textPrimary,
                  unselectedLabelColor: BurnColors.textSecondary,
                  labelStyle: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                  tabs: const [
                    Tab(key: Key('lyrics_tab_sync'), text: 'Sync & Edit Song'),
                    Tab(key: Key('lyrics_tab_raw'), text: 'Raw LRC / Text'),
                  ],
                ),
              ),
            ),
            if (_statusMessage != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  BurnSpace.s250,
                  BurnSpace.s150,
                  BurnSpace.s250,
                  0,
                ),
                child: Text(
                  _statusMessage!,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: BurnColors.laserAmber,
                  ),
                ),
              ),
            const SizedBox(height: BurnSpace.s150),
            Expanded(
              child: TabBarView(
                controller: _tabController,
                children: [
                  _buildSyncTab(context, range),
                  _buildRawTab(context),
                ],
              ),
            ),
            // Persistent bottom action row
            Padding(
              padding: EdgeInsets.fromLTRB(
                BurnSpace.s250,
                BurnSpace.s150,
                BurnSpace.s250,
                BurnLayout.modalBottomPadding(context),
              ),
              child: Row(
                children: [
                  TextButton(
                    onPressed: _isSaving
                        ? null
                        : () => Navigator.of(context).pop(false),
                    child: const Text('Cancel'),
                  ),
                  const Spacer(),
                  FilledButton.icon(
                    key: const Key('lyrics_save_btn'),
                    onPressed: _isSaving ? null : () => unawaited(_save()),
                    icon: _isSaving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.check_rounded, size: 18),
                    label: const Text('Save Lyrics'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSyncTab(
    BuildContext context,
    ({int startMs, int endMs})? range,
  ) {
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: BurnSpace.s250),
      children: [
        // Sync offset control card
        Material(
          color: BurnColors.cabinetSurface,
          borderRadius: BorderRadius.circular(BurnRadius.md),
          child: Padding(
            padding: const EdgeInsets.all(BurnSpace.s150),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Text('SYNC OFFSET', style: BurnTextStyles.rackLabel),
                    const Spacer(),
                    Text(
                      _formatOffsetLabel(_offsetMs),
                      key: const Key('lyrics_offset_label'),
                      style: BurnTextStyles.deckReadout.copyWith(
                        fontSize: 13,
                        color: _offsetMs == 0
                            ? BurnColors.textSecondary
                            : BurnColors.laserAmber,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: BurnSpace.s100),
                Wrap(
                  spacing: BurnSpace.s075,
                  runSpacing: BurnSpace.s075,
                  children: [
                    _OffsetChip(
                      key: const Key('lyrics_offset_minus_500'),
                      label: '-0.5s',
                      onTap: () => _adjustGlobalOffset(-500),
                    ),
                    _OffsetChip(
                      key: const Key('lyrics_offset_minus_100'),
                      label: '-0.1s',
                      onTap: () => _adjustGlobalOffset(-100),
                    ),
                    _OffsetChip(
                      key: const Key('lyrics_offset_plus_100'),
                      label: '+0.1s',
                      onTap: () => _adjustGlobalOffset(100),
                    ),
                    _OffsetChip(
                      key: const Key('lyrics_offset_plus_500'),
                      label: '+0.5s',
                      onTap: () => _adjustGlobalOffset(500),
                    ),
                    if (_offsetMs != 0)
                      _OffsetChip(
                        key: const Key('lyrics_offset_reset'),
                        label: 'Reset',
                        onTap: () => _adjustGlobalOffset(-_offsetMs),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        if (widget.onEditSongFromLyrics != null) ...[
          const SizedBox(height: BurnSpace.s150),
          Material(
            color: BurnColors.cabinetSurface,
            borderRadius: BorderRadius.circular(BurnRadius.md),
            child: Padding(
              padding: const EdgeInsets.all(BurnSpace.s150),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'EDIT SONG FROM LYRICS',
                    style: BurnTextStyles.rackLabel,
                  ),
                  const SizedBox(height: BurnSpace.s050),
                  Text(
                    range == null
                        ? 'Pin In and Out on lyric lines below to trim or splice this section.'
                        : 'Selected: ${TrackLyrics.formatLrcTimestamp(range.startMs)} to ${TrackLyrics.formatLrcTimestamp(range.endMs)}',
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: BurnColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: BurnSpace.s125),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.tonalIcon(
                      key: const Key('lyrics_open_splicer_btn'),
                      onPressed: range == null
                          ? null
                          : () {
                              Navigator.of(context).pop(false);
                              widget.onEditSongFromLyrics!(
                                range.startMs,
                                range.endMs,
                                const [],
                              );
                            },
                      icon: const Icon(Icons.content_cut_rounded, size: 18),
                      label: const Text('Edit Song in Splicer'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: BurnSpace.s200),
        if (_lines.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: BurnSpace.s300),
            child: Column(
              children: [
                const Text(
                  'No lyrics yet. Download from LRCLIB or add lines manually.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: BurnColors.textSecondary),
                ),
                const SizedBox(height: BurnSpace.s150),
                if (widget.onDownload != null)
                  FilledButton.icon(
                    onPressed: _isDownloading
                        ? null
                        : () => unawaited(_downloadLyrics()),
                    icon: _isDownloading
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.download_rounded, size: 18),
                    label: const Text('Download Lyrics'),
                  ),
              ],
            ),
          )
        else
          for (var i = 0; i < _lines.length; i++) _buildLineRow(context, i),
        const SizedBox(height: BurnSpace.s100),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const Key('lyrics_add_line_btn'),
            onPressed: _addLine,
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('Add Line'),
          ),
        ),
        const SizedBox(height: BurnSpace.s200),
      ],
    );
  }

  Widget _buildLineRow(BuildContext context, int index) {
    final line = _lines[index];
    final effectiveTs = line.effectiveTimestampMs(_offsetMs);
    final isStart = _startLineIndex == index;
    final isEnd = _endLineIndex == index;

    return Padding(
      padding: const EdgeInsets.only(bottom: BurnSpace.s075),
      child: Material(
        color: isStart || isEnd
            ? BurnColors.laserAmber.withValues(alpha: 0.12)
            : BurnColors.cabinetSurface,
        borderRadius: BorderRadius.circular(BurnRadius.sm),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            BurnSpace.s125,
            BurnSpace.s100,
            BurnSpace.s075,
            BurnSpace.s100,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: BurnSpace.s075,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: effectiveTs != null
                          ? BurnColors.cabinetSurfaceAlt
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: BurnColors.cabinetHairline),
                    ),
                    child: Text(
                      effectiveTs != null
                          ? TrackLyrics.formatLrcTimestamp(effectiveTs)
                          : 'PLAIN',
                      style: BurnTextStyles.deckReadoutMuted.copyWith(
                        fontSize: 11,
                        color: effectiveTs != null
                            ? BurnColors.laserAmber
                            : BurnColors.textMuted,
                      ),
                    ),
                  ),
                  const SizedBox(width: BurnSpace.s075),
                  _MiniIconBtn(
                    tooltip: 'Earlier 0.1s',
                    icon: Icons.remove_rounded,
                    onTap: () => _adjustLineTimestamp(index, -100),
                  ),
                  _MiniIconBtn(
                    tooltip: 'Later 0.1s',
                    icon: Icons.add_rounded,
                    onTap: () => _adjustLineTimestamp(index, 100),
                  ),
                  _MiniIconBtn(
                    tooltip: 'Stamp at current playhead',
                    icon: Icons.my_location_rounded,
                    onTap: () => _stampLineAtPlayhead(index),
                  ),
                  const Spacer(),
                  if (widget.onEditSongFromLyrics != null &&
                      effectiveTs != null) ...[
                    _PinChip(
                      key: Key('lyrics_pin_in_$index'),
                      label: 'In',
                      selected: isStart,
                      onTap: () {
                        BurnHaptics.tap();
                        setState(() {
                          _startLineIndex = isStart ? null : index;
                        });
                      },
                    ),
                    const SizedBox(width: 4),
                    _PinChip(
                      key: Key('lyrics_pin_out_$index'),
                      label: 'Out',
                      selected: isEnd,
                      onTap: () {
                        BurnHaptics.tap();
                        setState(() {
                          _endLineIndex = isEnd ? null : index;
                        });
                      },
                    ),
                  ],
                ],
              ),
              const SizedBox(height: BurnSpace.s075),
              InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: () => unawaited(_editLineText(index)),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 4,
                    horizontal: 2,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          line.text.isEmpty ? '(instrumental / blank)' : line.text,
                          style: TextStyle(
                            fontSize: 14,
                            color: line.text.isEmpty
                                ? BurnColors.textMuted
                                : BurnColors.textPrimary,
                            fontStyle: line.text.isEmpty
                                ? FontStyle.italic
                                : FontStyle.normal,
                          ),
                        ),
                      ),
                      const Icon(
                        Icons.edit_outlined,
                        size: 16,
                        color: BurnColors.textMuted,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRawTab(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: BurnSpace.s250),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: BurnSpace.s100,
            runSpacing: BurnSpace.s100,
            children: [
              if (widget.onDownload != null)
                FilledButton.tonalIcon(
                  key: const Key('lyrics_sheet_download_btn'),
                  onPressed: _isDownloading
                      ? null
                      : () => unawaited(_downloadLyrics()),
                  icon: _isDownloading
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.download_rounded, size: 18),
                  label: const Text('Download from LRCLIB'),
                ),
              OutlinedButton.icon(
                key: const Key('lyrics_sheet_clear_btn'),
                onPressed: () => unawaited(_clearLyrics()),
                icon: const Icon(Icons.delete_outline_rounded, size: 18),
                label: const Text('Clear Lyrics'),
              ),
            ],
          ),
          const SizedBox(height: BurnSpace.s150),
          Expanded(
            child: TextField(
              key: const Key('lyrics_raw_text_field'),
              controller: _rawController,
              expands: true,
              maxLines: null,
              minLines: null,
              textAlignVertical: TextAlignVertical.top,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 13,
                height: 1.45,
                color: BurnColors.textPrimary,
              ),
              decoration: const InputDecoration(
                hintText: '[00:12.50] Paste synced LRC or plain lyrics here…',
                alignLabelWithHint: true,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _OffsetChip extends StatelessWidget {
  const _OffsetChip({
    super.key,
    required this.label,
    required this.onTap,
  });

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: BurnColors.cabinetSurfaceAlt,
      borderRadius: BorderRadius.circular(BurnRadius.pill),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: BurnSpace.s150,
            vertical: BurnSpace.s075,
          ),
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: BurnColors.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}

class _MiniIconBtn extends StatelessWidget {
  const _MiniIconBtn({
    required this.tooltip,
    required this.icon,
    required this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
      iconSize: 16,
      color: BurnColors.textSecondary,
      onPressed: onTap,
      icon: Icon(icon),
    );
  }
}

class _PinChip extends StatelessWidget {
  const _PinChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected
          ? BurnColors.laserAmber
          : BurnColors.cabinetSurfaceAlt,
      borderRadius: BorderRadius.circular(6),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: selected
                  ? const Color(0xFF1A1200)
                  : BurnColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}
