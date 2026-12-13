import 'dart:io';

import 'package:flutter/material.dart';

import '../../../core/models/library_models.dart';
import '../../../core/theme/theme.dart';
import '../domain/playback_state.dart';

/// Spinning-disc Now Playing deck with scrub bar, transport controls,
/// tracklist drawer, and quick "Burn Copy" shortcut (`docs/PRD.md` §4 Journey D).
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

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final album = state.album;
    final track = state.currentTrack;

    return Scaffold(
      backgroundColor: BurnColors.cabinetBg,
      body: SafeArea(
        child: !state.hasTrack || album == null || track == null
            ? _EmptyDeckView(onClose: widget.onClose ?? () => Navigator.of(context).maybePop())
            : LayoutBuilder(
                builder: (context, constraints) {
                  final discSize = (constraints.maxWidth * 0.62).clamp(170.0, 268.0);
                  final totalMs = state.duration.inMilliseconds > 0
                      ? state.duration.inMilliseconds.toDouble()
                      : (track.durationMs > 0 ? track.durationMs.toDouble() : 1.0);
                  final currentMs = (_scrubMs ?? state.position.inMilliseconds.toDouble())
                      .clamp(0.0, totalMs);
                  final displayPosition = Duration(milliseconds: currentMs.round());
                  final displayDuration = Duration(milliseconds: totalMs.round());

                  return Column(
                    children: [
                      // Header stereo rack bar
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
                        child: Row(
                          children: [
                            IconButton(
                              key: const Key('now_playing_close'),
                              tooltip: 'Close Now Playing',
                              onPressed: widget.onClose ??
                                  () => Navigator.of(context).maybePop(),
                              icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30),
                            ),
                            Expanded(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Text(
                                    'NOW SPINNING',
                                    style: BurnTextStyles.rackLabel,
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
                            if (widget.onBurnAlbum != null)
                              IconButton(
                                key: const Key('now_playing_burn_cta'),
                                tooltip: 'Burn Copy of Album',
                                onPressed: () {
                                  BurnHaptics.tap();
                                  widget.onBurnAlbum!(album.id);
                                },
                                icon: const Icon(
                                  Icons.album_rounded,
                                  color: BurnColors.laserAmber,
                                ),
                              )
                            else
                              const SizedBox(width: 48),
                          ],
                        ),
                      ),
                      Expanded(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: Column(
                            children: [
                              const SizedBox(height: 16),
                              // Spinning optical disc deck
                              SpinningCdDisc(
                                key: const Key('now_playing_spinning_disc'),
                                size: discSize,
                                isSpinning: state.isPlaying,
                                coverFile: widget.coverFile,
                                isBlankCdr: album.isBurnedCd && widget.coverFile == null,
                                discLabel: album.isBurnedCd ? album.title.toUpperCase() : null,
                              ),
                              const SizedBox(height: 20),
                              if (album.isBurnedCd) ...[
                                CdrProvenanceBadge(
                                  burnedFromName: album.burnedFromName,
                                  burnedAt: album.burnedAt,
                                ),
                                const SizedBox(height: 14),
                              ],
                              // Track metadata
                              Text(
                                track.title,
                                key: const Key('now_playing_track_title'),
                                textAlign: TextAlign.center,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.3,
                                  color: BurnColors.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                album.artistName,
                                key: const Key('now_playing_artist_name'),
                                textAlign: TextAlign.center,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: BurnColors.textSecondary,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'TRACK ${state.currentIndex + 1} OF ${state.queue.length}',
                                style: BurnTextStyles.rackLabel.copyWith(
                                  fontSize: 10.5,
                                  color: BurnColors.textMuted,
                                ),
                              ),
                              if (state.errorMessage != null) ...[
                                const SizedBox(height: 10),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: BurnColors.statusError.withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: BurnColors.statusError.withValues(alpha: 0.4),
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
                              const SizedBox(height: 22),
                              // Scrub bar + tabular deck timestamps
                              Slider(
                                key: const Key('now_playing_scrub_slider'),
                                value: currentMs,
                                min: 0,
                                max: totalMs,
                                onChanged: (val) => setState(() => _scrubMs = val),
                                onChangeEnd: (val) {
                                  setState(() => _scrubMs = null);
                                  widget.controller.seek(
                                    Duration(milliseconds: val.round()),
                                  );
                                },
                              ),
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 6),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      formatDuration(displayPosition),
                                      style: BurnTextStyles.deckReadoutMuted,
                                    ),
                                    Text(
                                      formatDuration(displayDuration),
                                      style: BurnTextStyles.deckReadoutMuted,
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 20),
                              // Transport buttons
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  IconButton(
                                    key: const Key('now_playing_prev'),
                                    iconSize: 36,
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
                                          : BurnColors.textMuted,
                                    ),
                                  ),
                                  const SizedBox(width: 24),
                                  SizedBox(
                                    width: 68,
                                    height: 68,
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        gradient: BurnGradients.heroBurnCta,
                                        boxShadow: [
                                          BoxShadow(
                                            color: BurnColors.laserAmber
                                                .withValues(alpha: 0.35),
                                            blurRadius: 20,
                                            offset: const Offset(0, 6),
                                          ),
                                        ],
                                      ),
                                      child: IconButton(
                                        key: const Key('now_playing_play_pause'),
                                        tooltip: state.isPlaying ? 'Pause' : 'Play',
                                        onPressed: () {
                                          BurnHaptics.tap();
                                          widget.controller.togglePlayPause();
                                        },
                                        icon: state.isLoading
                                            ? const SizedBox(
                                                width: 24,
                                                height: 24,
                                                child: CircularProgressIndicator(
                                                  strokeWidth: 2.5,
                                                  color: Color(0xFF190A02),
                                                ),
                                              )
                                            : Icon(
                                                state.isPlaying
                                                    ? Icons.pause_rounded
                                                    : Icons.play_arrow_rounded,
                                                size: 36,
                                                color: const Color(0xFF190A02),
                                              ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 24),
                                  IconButton(
                                    key: const Key('now_playing_next'),
                                    iconSize: 36,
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
                                          : BurnColors.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 26),
                              // Tracklist drawer trigger
                              OutlinedButton.icon(
                                key: const Key('now_playing_tracklist_btn'),
                                onPressed: () => _openTracklistDrawer(
                                  context,
                                  album,
                                  state.queue,
                                  state.currentIndex,
                                ),
                                icon: const Icon(Icons.queue_music_rounded, size: 18),
                                label: Text('Album Tracklist (${state.queue.length})'),
                              ),
                              const SizedBox(height: 24),
                            ],
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
      ),
    );
  }

  void _openTracklistDrawer(
    BuildContext context,
    Album album,
    List<Track> queue,
    int currentIndex,
  ) {
    BurnHaptics.tap();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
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
                            const Text(
                              'UP NEXT • ALBUM QUEUE',
                              style: BurnTextStyles.rackLabel,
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
                        style: BurnTextStyles.deckReadoutMuted,
                      ),
                    ],
                  ),
                ),
                const Divider(),
                Expanded(
                  child: ListView.separated(
                    controller: scrollController,
                    itemCount: queue.length,
                    separatorBuilder: (_, _) => const Divider(indent: 56),
                    itemBuilder: (_, index) {
                      final item = queue[index];
                      final isCurrent = index == currentIndex;
                      return ListTile(
                        leading: SizedBox(
                          width: 28,
                          child: Center(
                            child: isCurrent
                                ? const Icon(
                                    Icons.graphic_eq_rounded,
                                    color: BurnColors.laserAmber,
                                    size: 20,
                                  )
                                : Text(
                                    item.trackNumber.toString().padLeft(2, '0'),
                                    style: BurnTextStyles.deckReadoutMuted,
                                  ),
                          ),
                        ),
                        title: Text(
                          item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: isCurrent ? FontWeight.w800 : FontWeight.w600,
                            color: isCurrent
                                ? BurnColors.laserAmber
                                : BurnColors.textPrimary,
                          ),
                        ),
                        trailing: Text(
                          formatDuration(item.duration),
                          style: BurnTextStyles.deckReadoutMuted,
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
        const Expanded(
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SpinningCdDisc(size: 160, isBlankCdr: true),
                SizedBox(height: 18),
                Text(
                  'CD Tray Empty',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
                SizedBox(height: 6),
                Text(
                  'Open any jewel case on your shelf to play a track.',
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
