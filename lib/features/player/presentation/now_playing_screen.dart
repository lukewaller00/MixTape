import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/models/library_models.dart';
import '../../../core/theme/theme.dart';
import '../../lyrics/domain/lyrics_models.dart';
import '../domain/playback_state.dart';

/// Now Playing view framing the square `1:1` album cover centered with even
/// edge padding aligned to the dedicated top bar buttons, over a seamless
/// cover-derived gradient flowing through the playback controls, tracklist
/// drawer, and synced lyrics section (`docs/PRD.md` §4 Journey D).
class NowPlayingView extends StatefulWidget {
  const NowPlayingView({
    super.key,
    required this.state,
    required this.controller,
    this.coverFile,
    this.onClose,
    this.onBurnAlbum,
    this.lyrics,
    this.isDownloadingLyrics = false,
    this.onDownloadLyrics,
    this.onEditLyrics,
    this.onSeekToLyric,
  });

  final BurnPlaybackState state;
  final PlaybackController controller;
  final File? coverFile;
  final VoidCallback? onClose;
  final ValueChanged<String>? onBurnAlbum;
  final TrackLyrics? lyrics;
  final bool isDownloadingLyrics;
  final VoidCallback? onDownloadLyrics;
  final VoidCallback? onEditLyrics;
  final ValueChanged<Duration>? onSeekToLyric;

  @override
  State<NowPlayingView> createState() => _NowPlayingViewState();
}

class _NowPlayingViewState extends State<NowPlayingView> {
  final ScrollController _lyricsScrollController = ScrollController();
  double? _scrubMs;
  late AlbumVisualPalette _palette;
  int _paletteEpoch = 0;
  int _lastActiveLyricIndex = -1;

  @override
  void initState() {
    super.initState();
    _palette = _fallbackPalette(widget.state.album);
    _loadPaletteFromCover();
  }

  @override
  void dispose() {
    _lyricsScrollController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant NowPlayingView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldAlbum = oldWidget.state.album;
    final newAlbum = widget.state.album;
    final albumChanged = oldAlbum?.id != newAlbum?.id ||
        oldAlbum?.title != newAlbum?.title ||
        oldAlbum?.artistName != newAlbum?.artistName;
    final coverChanged = oldWidget.coverFile?.path != widget.coverFile?.path;
    if (albumChanged || coverChanged) {
      if (albumChanged) {
        _palette = _fallbackPalette(newAlbum);
      }
      _loadPaletteFromCover();
    }
    if (oldWidget.state.currentTrack?.id != widget.state.currentTrack?.id ||
        oldWidget.lyrics?.trackId != widget.lyrics?.trackId) {
      _lastActiveLyricIndex = -1;
    }
  }

  void _scrollLyricsToActive(int activeIndex) {
    if (activeIndex < 0 || activeIndex == _lastActiveLyricIndex) return;
    _lastActiveLyricIndex = activeIndex;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_lyricsScrollController.hasClients) return;
      final maxExtent = _lyricsScrollController.position.maxScrollExtent;
      final target = (activeIndex * 46.0 - 70.0).clamp(0.0, maxExtent);
      unawaited(
        _lyricsScrollController.animateTo(
          target,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
        ),
      );
    });
  }

  AlbumVisualPalette _fallbackPalette(Album? album) {
    if (album != null) {
      return AlbumVisualPalette.fromMetadata(album.title, album.artistName);
    }
    return AlbumVisualPalette.fromColors(
      dominant: BurnColors.cabinetSurface,
      vibrant: BurnColors.laserAmber,
    );
  }

  void _loadPaletteFromCover() {
    final file = widget.coverFile;
    if (file == null) return;
    final epoch = ++_paletteEpoch;
    AlbumVisualPalette.extractFromFile(file).then((extracted) {
      if (!mounted || epoch != _paletteEpoch || extracted == null) return;
      setState(() => _palette = extracted);
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final album = state.album;
    final track = state.currentTrack;

    if (!state.hasTrack || album == null || track == null) {
      return Scaffold(
        backgroundColor: BurnColors.cabinetBg,
        body: SafeArea(
          child: _EmptyDeckView(
            onClose: widget.onClose ?? () => Navigator.of(context).maybePop(),
          ),
        ),
      );
    }

    final palette = _palette;
    final bottomPadding = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      backgroundColor: palette.deep,
      body: LayoutBuilder(
        builder: (context, constraints) {
          const horizontalMargin = BurnSpace.s300;
          final isCompact = constraints.maxHeight < 680;
          final maxCoverWidth = (constraints.maxWidth - horizontalMargin * 2)
              .clamp(160.0, 420.0);
          final maxCoverHeight =
              constraints.maxHeight * (isCompact ? 0.38 : 0.42);
          final coverSize =
              math.min(maxCoverWidth, maxCoverHeight).clamp(160.0, 380.0);
          final underCoverColor =
              Color.lerp(palette.coverTop, palette.base, 0.45)!;
          final totalMs = state.duration.inMilliseconds > 0
              ? state.duration.inMilliseconds.toDouble()
              : (track.durationMs > 0 ? track.durationMs.toDouble() : 1.0);
          final currentMs =
              (_scrubMs ?? state.position.inMilliseconds.toDouble())
                  .clamp(0.0, totalMs);
          final displayPosition = Duration(milliseconds: currentMs.round());
          final displayDuration = Duration(milliseconds: totalMs.round());

          return Stack(
            fit: StackFit.expand,
            children: [
              // Continuous album-derived gradient across header, artwork frame, and controls
              Positioned.fill(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 280),
                  curve: Curves.easeOutCubic,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        underCoverColor,
                        palette.base,
                        palette.deep,
                      ],
                      stops: const [0.0, 0.46, 1.0],
                    ),
                  ),
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Dedicated top bar aligned flush with the framed album cover edges
                  SafeArea(
                    bottom: false,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        horizontalMargin,
                        isCompact ? BurnSpace.s100 : BurnSpace.s150,
                        horizontalMargin,
                        BurnSpace.s100,
                      ),
                      child: Row(
                        children: [
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.10),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.12),
                                width: 1,
                              ),
                            ),
                            child: IconButton(
                              key: const Key('now_playing_close'),
                              tooltip: 'Close Now Playing',
                              constraints: const BoxConstraints(
                                minWidth: BurnTouch.minTarget,
                                minHeight: BurnTouch.minTarget,
                              ),
                              onPressed: widget.onClose ??
                                  () => Navigator.of(context).maybePop(),
                              icon: const Icon(
                                Icons.keyboard_arrow_down_rounded,
                                size: 26,
                                color: BurnColors.textPrimary,
                              ),
                            ),
                          ),
                          Expanded(
                            child: Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 10),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    'NOW PLAYING',
                                    style: BurnTextStyles.rackLabel.copyWith(
                                      fontSize: 9.5,
                                      color:
                                          Colors.white.withValues(alpha: 0.72),
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    album.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: BurnColors.textPrimary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.10),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.12),
                                width: 1,
                              ),
                            ),
                            child: IconButton(
                              key: const Key('now_playing_tracklist_btn'),
                              tooltip: 'Album Tracklist (${state.queue.length})',
                              constraints: const BoxConstraints(
                                minWidth: BurnTouch.minTarget,
                                minHeight: BurnTouch.minTarget,
                              ),
                              onPressed: () {
                                BurnHaptics.tap();
                                _openTracklistDrawer(
                                  context,
                                  album,
                                  state.queue,
                                  state.currentIndex,
                                  palette,
                                );
                              },
                              icon: const Icon(
                                Icons.queue_music_rounded,
                                size: 22,
                                color: BurnColors.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  // Scrollable centered artwork frame + seamless controls + synced lyrics
                  Expanded(
                    child: SingleChildScrollView(
                      padding: EdgeInsets.fromLTRB(
                        horizontalMargin,
                        isCompact ? BurnSpace.s100 : BurnSpace.s200,
                        horizontalMargin,
                        BurnSpace.s300 + bottomPadding,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // Centered framed 1:1 album cover (no CD graphic)
                          Center(
                            child: Container(
                              width: coverSize,
                              height: coverSize,
                              decoration: BoxDecoration(
                                borderRadius:
                                    BorderRadius.circular(BurnRadius.md),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.12),
                                  width: 1,
                                ),
                              ),
                              child: ClipRRect(
                                borderRadius:
                                    BorderRadius.circular(BurnRadius.md - 1),
                                child: KeyedSubtree(
                                  key: const Key('now_playing_spinning_disc'),
                                  child: FullBleedAlbumArtwork(
                                    albumTitle: album.title,
                                    artistName: album.artistName,
                                    coverFile: widget.coverFile,
                                    palette: palette,
                                    showDiscAccent: false,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          SizedBox(
                            height:
                                isCompact ? BurnSpace.s150 : BurnSpace.s300,
                          ),
                          if (album.isBurnedCd) ...[
                            Align(
                              alignment: Alignment.centerLeft,
                              child: CdrProvenanceBadge(
                                burnedFromName: album.burnedFromName,
                                burnedAt: album.burnedAt,
                              ),
                            ),
                            SizedBox(
                              height: isCompact
                                  ? BurnSpace.s100
                                  : BurnSpace.s150,
                            ),
                          ],
                          Text(
                            track.title,
                            key: const Key('now_playing_track_title'),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context)
                                .textTheme
                                .headlineSmall
                                ?.copyWith(
                                  fontSize: isCompact ? 22 : 24,
                                ),
                          ),
                          const SizedBox(height: BurnSpace.s050),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Expanded(
                                child: Text(
                                  album.artistName,
                                  key: const Key('now_playing_artist_name'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w500,
                                    color: Colors.white.withValues(alpha: 0.84),
                                  ),
                                ),
                              ),
                              const SizedBox(width: BurnSpace.s150),
                              Text(
                                'TRACK ${state.currentIndex + 1} OF ${state.queue.length}',
                                style: Theme.of(context)
                                    .textTheme
                                    .labelSmall
                                    ?.copyWith(
                                      fontSize: 10,
                                      color:
                                          Colors.white.withValues(alpha: 0.62),
                                    ),
                              ),
                            ],
                          ),
                          if (state.errorMessage != null) ...[
                            const SizedBox(height: BurnSpace.s150),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: BurnSpace.s150,
                                vertical: BurnSpace.s100,
                              ),
                              decoration: BoxDecoration(
                                color: BurnColors.statusError
                                    .withValues(alpha: 0.14),
                                borderRadius:
                                    BorderRadius.circular(BurnRadius.sm),
                                border: Border.all(
                                  color: BurnColors.statusError
                                      .withValues(alpha: 0.4),
                                ),
                              ),
                              child: Text(
                                state.errorMessage!,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: BurnColors.statusError,
                                ),
                              ),
                            ),
                          ],
                          SizedBox(
                            height:
                                isCompact ? BurnSpace.s100 : BurnSpace.s200,
                          ),
                          // Scrub bar flush-aligned with title and timestamps
                          SliderTheme(
                            data: SliderTheme.of(context).copyWith(
                              trackHeight: 3.5,
                              activeTrackColor: palette.accent,
                              inactiveTrackColor:
                                  Colors.white.withValues(alpha: 0.16),
                              thumbColor: BurnColors.textPrimary,
                              thumbShape: const RoundSliderThumbShape(
                                enabledThumbRadius: 6,
                              ),
                              overlayShape: const RoundSliderOverlayShape(
                                overlayRadius: 14,
                              ),
                              overlayColor:
                                  palette.accent.withValues(alpha: 0.18),
                            ),
                            child: Slider(
                              key: const Key('now_playing_scrub_slider'),
                              padding: const EdgeInsets.symmetric(
                                vertical: BurnSpace.s100,
                              ),
                              value: currentMs,
                              min: 0,
                              max: totalMs,
                              onChanged: (val) =>
                                  setState(() => _scrubMs = val),
                              onChangeEnd: (val) {
                                setState(() => _scrubMs = null);
                                widget.controller.seek(
                                  Duration(milliseconds: val.round()),
                                );
                              },
                            ),
                          ),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                formatDuration(displayPosition),
                                style: BurnTextStyles.deckReadoutMuted.copyWith(
                                  color: Colors.white.withValues(alpha: 0.62),
                                ),
                              ),
                              Text(
                                formatDuration(displayDuration),
                                style: BurnTextStyles.deckReadoutMuted.copyWith(
                                  color: Colors.white.withValues(alpha: 0.62),
                                ),
                              ),
                            ],
                          ),
                          SizedBox(
                            height:
                                isCompact ? BurnSpace.s100 : BurnSpace.s200,
                          ),
                          // Transport buttons (>=48dp touch targets)
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              IconButton(
                                key: const Key('now_playing_prev'),
                                constraints: const BoxConstraints(
                                  minWidth: BurnTouch.minTarget,
                                  minHeight: BurnTouch.minTarget,
                                ),
                                iconSize: 32,
                                tooltip: 'Previous track',
                                onPressed: state.hasPrevious
                                    ? () {
                                        BurnHaptics.tap();
                                        widget.controller.skipToPrevious();
                                      }
                                    : null,
                                icon: Icon(
                                  Icons.skip_previous_rounded,
                                  color: state.hasPrevious
                                      ? BurnColors.textPrimary
                                      : Colors.white.withValues(alpha: 0.32),
                                ),
                              ),
                              const SizedBox(width: BurnSpace.s400),
                              SizedBox(
                                width: BurnSpace.s800,
                                height: BurnSpace.s800,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: palette.accent,
                                  ),
                                  child: IconButton(
                                    key: const Key('now_playing_play_pause'),
                                    tooltip: state.isPlaying ? 'Pause' : 'Play',
                                    onPressed: () {
                                      BurnHaptics.tap();
                                      widget.controller.togglePlayPause();
                                    },
                                    icon: state.isLoading
                                        ? SizedBox(
                                            width: 24,
                                            height: 24,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2.5,
                                              color: palette.onAccent,
                                            ),
                                          )
                                        : Icon(
                                            state.isPlaying
                                                ? Icons.pause_rounded
                                                : Icons.play_arrow_rounded,
                                            size: 34,
                                            color: palette.onAccent,
                                          ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: BurnSpace.s400),
                              IconButton(
                                key: const Key('now_playing_next'),
                                constraints: const BoxConstraints(
                                  minWidth: BurnTouch.minTarget,
                                  minHeight: BurnTouch.minTarget,
                                ),
                                iconSize: 32,
                                tooltip: 'Next track',
                                onPressed: state.hasNext
                                    ? () {
                                        BurnHaptics.tap();
                                        widget.controller.skipToNext();
                                      }
                                    : null,
                                icon: Icon(
                                  Icons.skip_next_rounded,
                                  color: state.hasNext
                                      ? BurnColors.textPrimary
                                      : Colors.white.withValues(alpha: 0.32),
                                ),
                              ),
                            ],
                          ),
                          SizedBox(
                            height:
                                isCompact ? BurnSpace.s150 : BurnSpace.s250,
                          ),
                          // Synced lyrics panel underneath the player controls
                          _buildLyricsCard(
                            context,
                            palette: palette,
                            displayPosition: displayPosition,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildLyricsCard(
    BuildContext context, {
    required AlbumVisualPalette palette,
    required Duration displayPosition,
  }) {
    final lyrics = widget.lyrics;
    final hasLyrics = lyrics != null && !lyrics.isEmpty;
    final isSynced = hasLyrics && lyrics.isSynced;
    final activeIndex = isSynced ? lyrics.activeLineIndexAt(displayPosition) : -1;
    if (isSynced) {
      _scrollLyricsToActive(activeIndex);
    }

    final badgeLabel = !hasLyrics ? 'OFFLINE' : (isSynced ? 'SYNCED' : 'PLAIN');
    final badgeColor = isSynced
        ? palette.accent
        : Colors.white.withValues(alpha: 0.60);

    return Container(
      key: const Key('now_playing_lyrics_card'),
      padding: const EdgeInsets.all(BurnSpace.s200),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(BurnRadius.md),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.10),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Text('LYRICS', style: BurnTextStyles.rackLabel),
              const SizedBox(width: BurnSpace.s100),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: isSynced
                      ? palette.accent.withValues(alpha: 0.16)
                      : Colors.white.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(BurnRadius.pill),
                  border: Border.all(
                    color: badgeColor.withValues(alpha: 0.38),
                    width: 0.8,
                  ),
                ),
                child: Text(
                  badgeLabel,
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.8,
                    color: badgeColor,
                  ),
                ),
              ),
              const Spacer(),
              if (widget.onDownloadLyrics != null)
                IconButton(
                  key: const Key('now_playing_lyrics_download_btn'),
                  tooltip: hasLyrics ? 'Re-download lyrics' : 'Download lyrics',
                  visualDensity: VisualDensity.compact,
                  onPressed: widget.isDownloadingLyrics
                      ? null
                      : () {
                          BurnHaptics.tap();
                          widget.onDownloadLyrics!();
                        },
                  icon: widget.isDownloadingLyrics
                      ? SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: palette.accent,
                          ),
                        )
                      : Icon(
                          Icons.download_rounded,
                          size: 20,
                          color: Colors.white.withValues(alpha: 0.84),
                        ),
                ),
              if (widget.onEditLyrics != null)
                IconButton(
                  key: const Key('now_playing_lyrics_edit_btn'),
                  tooltip: 'Adjust Lyrics & Edit Song',
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    BurnHaptics.tap();
                    widget.onEditLyrics!();
                  },
                  icon: Icon(
                    Icons.tune_rounded,
                    size: 20,
                    color: Colors.white.withValues(alpha: 0.84),
                  ),
                ),
            ],
          ),
          const SizedBox(height: BurnSpace.s150),
          if (hasLyrics) ...[
            SizedBox(
              height: 220,
              child: ListView.builder(
                controller: _lyricsScrollController,
                itemCount: lyrics.lines.length,
                itemExtent: 46,
                itemBuilder: (_, index) {
                  final line = lyrics.lines[index];
                  final isActive = index == activeIndex;
                  final effectiveTs = line.effectiveTimestampMs(lyrics.offsetMs);
                  final isPast = activeIndex >= 0 && index < activeIndex;
                  return InkWell(
                    key: Key('now_playing_lyric_line_$index'),
                    borderRadius: BorderRadius.circular(8),
                    onTap: effectiveTs == null
                        ? null
                        : () {
                            BurnHaptics.tap();
                            final target = Duration(milliseconds: effectiveTs);
                            if (widget.onSeekToLyric != null) {
                              widget.onSeekToLyric!(target);
                            } else {
                              unawaited(widget.controller.seek(target));
                            }
                          },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 4,
                      ),
                      child: Row(
                        children: [
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            width: 3,
                            height: isActive ? 24 : 0,
                            margin: const EdgeInsets.only(right: 10),
                            decoration: BoxDecoration(
                              color: isActive
                                  ? palette.accent
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(99),
                            ),
                          ),
                          Expanded(
                            child: Text(
                              line.text.isEmpty ? '♪' : line.text,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: isActive ? 16 : 14.5,
                                fontWeight: isActive
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: isActive
                                    ? BurnColors.textPrimary
                                    : Colors.white.withValues(
                                        alpha: isPast ? 0.42 : 0.56,
                                      ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            if (widget.onEditLyrics != null) ...[
              const SizedBox(height: BurnSpace.s100),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: palette.accent,
                    padding: const EdgeInsets.symmetric(
                      horizontal: BurnSpace.s100,
                    ),
                  ),
                  onPressed: () {
                    BurnHaptics.tap();
                    widget.onEditLyrics!();
                  },
                  icon: const Icon(Icons.edit_note_rounded, size: 18),
                  label: const Text('Adjust Lyrics & Edit Song'),
                ),
              ),
            ],
          ] else ...[
            Text(
              'Download synced lyrics for this track or paste your own to adjust timing & splice sections.',
              style: TextStyle(
                fontSize: 13,
                height: 1.4,
                color: Colors.white.withValues(alpha: 0.68),
              ),
            ),
            const SizedBox(height: BurnSpace.s150),
            Wrap(
              spacing: BurnSpace.s100,
              runSpacing: BurnSpace.s100,
              children: [
                if (widget.onDownloadLyrics != null)
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: palette.accent,
                      foregroundColor: palette.onAccent,
                      minimumSize: const Size(0, 42),
                    ),
                    onPressed: widget.isDownloadingLyrics
                        ? null
                        : () {
                            BurnHaptics.tap();
                            widget.onDownloadLyrics!();
                          },
                    icon: widget.isDownloadingLyrics
                        ? SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: palette.onAccent,
                            ),
                          )
                        : const Icon(Icons.download_rounded, size: 17),
                    label: const Text('Download Lyrics'),
                  ),
                if (widget.onEditLyrics != null)
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: BurnColors.textPrimary,
                      side: BorderSide(
                        color: Colors.white.withValues(alpha: 0.22),
                      ),
                      minimumSize: const Size(0, 42),
                    ),
                    onPressed: () {
                      BurnHaptics.tap();
                      widget.onEditLyrics!();
                    },
                    icon: const Icon(Icons.edit_note_rounded, size: 17),
                    label: const Text('Add Lyrics'),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  void _openTracklistDrawer(
    BuildContext context,
    Album album,
    List<Track> queue,
    int currentIndex,
    AlbumVisualPalette palette,
  ) {
    BurnHaptics.tap();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Color.lerp(palette.deep, BurnColors.cabinetSurface, 0.35),
      builder: (sheetCtx) {
        return DraggableScrollableSheet(
          initialChildSize: 0.55,
          minChildSize: 0.35,
          maxChildSize: 0.85,
          expand: false,
          builder: (_, scrollController) {
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'UP NEXT • ALBUM QUEUE',
                              style: BurnTextStyles.rackLabel.copyWith(
                                color: Colors.white.withValues(alpha: 0.54),
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              album.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Text(
                        '${queue.length} tracks',
                        style: BurnTextStyles.deckReadoutMuted.copyWith(
                          color: Colors.white.withValues(alpha: 0.56),
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(
                  height: 1,
                  color: Colors.white.withValues(alpha: 0.08),
                ),
                Expanded(
                  child: ListView.separated(
                    controller: scrollController,
                    itemCount: queue.length,
                    separatorBuilder: (_, _) => Divider(
                      height: 1,
                      indent: 56,
                      color: Colors.white.withValues(alpha: 0.08),
                    ),
                    itemBuilder: (_, index) {
                      final item = queue[index];
                      final isCurrent = index == currentIndex;
                      return ListTile(
                        leading: SizedBox(
                          width: 28,
                          child: Center(
                            child: isCurrent
                                ? Icon(
                                    Icons.graphic_eq_rounded,
                                    color: palette.accent,
                                    size: 20,
                                  )
                                : Text(
                                    item.trackNumber.toString().padLeft(2, '0'),
                                    style: BurnTextStyles.deckReadoutMuted
                                        .copyWith(
                                      color:
                                          Colors.white.withValues(alpha: 0.48),
                                    ),
                                  ),
                          ),
                        ),
                        title: Text(
                          item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight:
                                isCurrent ? FontWeight.w800 : FontWeight.w600,
                            color: isCurrent
                                ? palette.accent
                                : BurnColors.textPrimary,
                          ),
                        ),
                        trailing: Text(
                          formatDuration(item.duration),
                          style: BurnTextStyles.deckReadoutMuted.copyWith(
                            color: Colors.white.withValues(alpha: 0.56),
                          ),
                        ),
                        onTap: () {
                          BurnHaptics.tap();
                          widget.controller.skipToQueueIndex(index);
                          Navigator.of(sheetCtx).pop();
                        },
                      );
                    },
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _EmptyDeckView extends StatelessWidget {
  const _EmptyDeckView({required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: IconButton(
            onPressed: onClose,
            icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30),
          ),
        ),
        Expanded(
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 140,
                  height: 140,
                  decoration: BoxDecoration(
                    color: BurnColors.cabinetSurface,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: BurnColors.cabinetBorder,
                      width: 1,
                    ),
                  ),
                  child: const Icon(
                    Icons.music_note_rounded,
                    size: 52,
                    color: BurnColors.textMuted,
                  ),
                ),
                const SizedBox(height: 20),
                const Text(
                  'Nothing Playing',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Open any album on your shelf to play a track.',
                  style: TextStyle(color: BurnColors.textSecondary),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
