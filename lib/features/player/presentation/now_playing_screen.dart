import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/models/library_models.dart';
import '../../../core/theme/theme.dart';
import '../domain/playback_state.dart';

/// Full-bleed Now Playing view whose album cover fills the top edge-to-edge
/// and fades its extracted palette seamlessly into the scrub bar, transport
/// controls, and tracklist drawer (`docs/PRD.md` §4 Journey D).
class NowPlayingView extends StatefulWidget {
  const NowPlayingView({
    super.key,
    required this.state,
    required this.controller,
    this.coverFile,
    this.onClose,
    this.onBurnAlbum,
  });

  final BurnPlaybackState state;
  final PlaybackController controller;
  final File? coverFile;
  final VoidCallback? onClose;
  final ValueChanged<String>? onBurnAlbum;

  @override
  State<NowPlayingView> createState() => _NowPlayingViewState();
}

class _NowPlayingViewState extends State<NowPlayingView> {
  double? _scrubMs;
  late AlbumVisualPalette _palette;
  int _paletteEpoch = 0;

  @override
  void initState() {
    super.initState();
    _palette = _fallbackPalette(widget.state.album);
    _loadPaletteFromCover();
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
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Continuous album-derived gradient filling the entire page seamlessly
          Positioned.fill(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 280),
              curve: Curves.easeOutCubic,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    palette.base,
                    palette.base,
                    palette.deep,
                  ],
                  stops: const [0.0, 0.52, 1.0],
                ),
              ),
            ),
          ),
          // Scrollable full-bleed artwork + balanced seamless controls
          LayoutBuilder(
            builder: (context, constraints) {
              final isCompact = constraints.maxHeight < 680;
              final coverHeight = math
                  .min(
                    constraints.maxWidth * 0.98,
                    constraints.maxHeight * (isCompact ? 0.44 : 0.48),
                  )
                  .clamp(180.0, 440.0);
              final totalMs = state.duration.inMilliseconds > 0
                  ? state.duration.inMilliseconds.toDouble()
                  : (track.durationMs > 0 ? track.durationMs.toDouble() : 1.0);
              final currentMs =
                  (_scrubMs ?? state.position.inMilliseconds.toDouble())
                      .clamp(0.0, totalMs);
              final displayPosition = Duration(milliseconds: currentMs.round());
              final displayDuration = Duration(milliseconds: totalMs.round());

              return SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: IntrinsicHeight(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Full-bleed edge-to-edge album cover (no CD graphic)
                        SizedBox(
                          height: coverHeight,
                          width: double.infinity,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              KeyedSubtree(
                                key: const Key('now_playing_spinning_disc'),
                                child: FullBleedAlbumArtwork(
                                  albumTitle: album.title,
                                  artistName: album.artistName,
                                  coverFile: widget.coverFile,
                                  palette: palette,
                                  showDiscAccent: false,
                                ),
                              ),
                              // Subtle top vignette for floating header legibility
                              Positioned(
                                top: 0,
                                left: 0,
                                right: 0,
                                height: 112,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [
                                        Colors.black.withValues(alpha: 0.44),
                                        Colors.transparent,
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              // Seamless bottom fade straight into palette.base
                              Positioned.fill(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [
                                        Colors.transparent,
                                        Colors.transparent,
                                        palette.base.withValues(alpha: 0.42),
                                        palette.base.withValues(alpha: 0.88),
                                        palette.base,
                                      ],
                                      stops: const [0.0, 0.42, 0.68, 0.88, 1.0],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        // Balanced cover-tinted controls anchored cleanly to bottom safe area
                        Expanded(
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(
                              BurnSpace.s300,
                              isCompact ? BurnSpace.s0 : BurnSpace.s150,
                              BurnSpace.s300,
                              (isCompact ? BurnSpace.s200 : BurnSpace.s300) +
                                  bottomPadding,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (!isCompact) const Spacer(),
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
                                        key: const Key(
                                          'now_playing_artist_name',
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w500,
                                          color: Colors.white
                                              .withValues(alpha: 0.84),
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
                                            color: Colors.white
                                                .withValues(alpha: 0.62),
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
                                      borderRadius: BorderRadius.circular(
                                        BurnRadius.sm,
                                      ),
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
                                  height: isCompact
                                      ? BurnSpace.s150
                                      : BurnSpace.s300,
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
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      formatDuration(displayPosition),
                                      style: BurnTextStyles.deckReadoutMuted
                                          .copyWith(
                                        color: Colors.white
                                            .withValues(alpha: 0.62),
                                      ),
                                    ),
                                    Text(
                                      formatDuration(displayDuration),
                                      style: BurnTextStyles.deckReadoutMuted
                                          .copyWith(
                                        color: Colors.white
                                            .withValues(alpha: 0.62),
                                      ),
                                    ),
                                  ],
                                ),
                                SizedBox(
                                  height: isCompact
                                      ? BurnSpace.s100
                                      : BurnSpace.s300,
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
                                              widget.controller
                                                  .skipToPrevious();
                                            }
                                          : null,
                                      icon: Icon(
                                        Icons.skip_previous_rounded,
                                        color: state.hasPrevious
                                            ? BurnColors.textPrimary
                                            : Colors.white
                                                .withValues(alpha: 0.32),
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
                                          key: const Key(
                                            'now_playing_play_pause',
                                          ),
                                          tooltip:
                                              state.isPlaying ? 'Pause' : 'Play',
                                          onPressed: () {
                                            BurnHaptics.tap();
                                            widget.controller.togglePlayPause();
                                          },
                                          icon: state.isLoading
                                              ? SizedBox(
                                                  width: 24,
                                                  height: 24,
                                                  child:
                                                      CircularProgressIndicator(
                                                    strokeWidth: 2.5,
                                                    color: palette.onAccent,
                                                  ),
                                                )
                                              : Icon(
                                                  state.isPlaying
                                                      ? Icons.pause_rounded
                                                      : Icons
                                                          .play_arrow_rounded,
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
                                            : Colors.white
                                                .withValues(alpha: 0.32),
                                      ),
                                    ),
                                  ],
                                ),
                                if (!isCompact)
                                  const Spacer()
                                else
                                  const SizedBox(height: BurnSpace.s150),
                                // Seamless translucent glass tracklist drawer trigger
                                SizedBox(
                                  width: double.infinity,
                                  child: FilledButton.icon(
                                    key: const Key('now_playing_tracklist_btn'),
                                    style: FilledButton.styleFrom(
                                      backgroundColor:
                                          Colors.white.withValues(alpha: 0.10),
                                      foregroundColor: BurnColors.textPrimary,
                                      elevation: 0,
                                      minimumSize: const Size(
                                        BurnTouch.minTarget,
                                        BurnTouch.minTarget,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(
                                          BurnRadius.sm,
                                        ),
                                        side: BorderSide(
                                          color: Colors.white
                                              .withValues(alpha: 0.14),
                                        ),
                                      ),
                                    ),
                                    onPressed: () => _openTracklistDrawer(
                                      context,
                                      album,
                                      state.queue,
                                      state.currentIndex,
                                      palette,
                                    ),
                                    icon: const Icon(
                                      Icons.queue_music_rounded,
                                      size: 18,
                                    ),
                                    label: Text(
                                      'Album Tracklist (${state.queue.length})',
                                    ),
                                  ),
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
            },
          ),
          // Floating translucent top bar layered over full-bleed artwork
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: Row(
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.34),
                        shape: BoxShape.circle,
                      ),
                      child: IconButton(
                        key: const Key('now_playing_close'),
                        tooltip: 'Close Now Playing',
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
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'NOW PLAYING',
                              style: BurnTextStyles.rackLabel.copyWith(
                                fontSize: 9.5,
                                color: Colors.white.withValues(alpha: 0.76),
                                shadows: [
                                  Shadow(
                                    color: Colors.black.withValues(alpha: 0.45),
                                    blurRadius: 8,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              album.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: BurnColors.textPrimary,
                                shadows: [
                                  Shadow(
                                    color: Colors.black.withValues(alpha: 0.45),
                                    blurRadius: 8,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (widget.onBurnAlbum != null)
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.34),
                          shape: BoxShape.circle,
                        ),
                        child: IconButton(
                          key: const Key('now_playing_burn_cta'),
                          tooltip: 'Burn Copy of Album',
                          onPressed: () {
                            BurnHaptics.tap();
                            widget.onBurnAlbum!(album.id);
                          },
                          icon: Icon(
                            Icons.album_rounded,
                            size: 20,
                            color: palette.accent,
                          ),
                        ),
                      )
                    else
                      const SizedBox(width: 48),
                  ],
                ),
              ),
            ),
          ),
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
