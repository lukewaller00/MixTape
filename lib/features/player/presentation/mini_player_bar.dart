import 'dart:io';

import 'package:flutter/material.dart';

import '../../../core/theme/theme.dart';
import '../domain/playback_state.dart';

/// Persistent tactile mini-player bar docked above the bottom edge whenever an
/// album queue is active (`docs/PRD.md` §4 Journey D).
class MiniPlayerBarView extends StatelessWidget {
  const MiniPlayerBarView({
    super.key,
    required this.state,
    required this.onTogglePlayPause,
    required this.onSkipNext,
    required this.onTap,
    this.coverFile,
    this.applyBottomSafeArea = true,
  });

  final BurnPlaybackState state;
  final VoidCallback onTogglePlayPause;
  final VoidCallback onSkipNext;
  final VoidCallback onTap;
  final File? coverFile;
  final bool applyBottomSafeArea;

  @override
  Widget build(BuildContext context) {
    final track = state.currentTrack;
    final album = state.album;
    if (!state.hasTrack || track == null || album == null) {
      return const SizedBox.shrink();
    }

    final bar = Padding(
      padding: const EdgeInsets.fromLTRB(
        BurnSpace.s150,
        BurnSpace.s0,
        BurnSpace.s150,
        BurnSpace.s100,
      ),
      child: Material(
        color: BurnColors.cabinetElevated.withValues(alpha: 0.94),
        borderRadius: BorderRadius.circular(BurnRadius.md),
        elevation: 0,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const Key('mini_player_bar'),
          onTap: () {
            BurnHaptics.tap();
            onTap();
          },
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(BurnRadius.md),
              border: Border.all(color: BurnColors.jewelRim),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 64),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: BurnSpace.s150,
                      vertical: BurnSpace.s100,
                    ),
                    child: Row(
                      children: [
                        SpinningCdDisc(
                          size: 40,
                          isSpinning: state.isPlaying,
                          coverFile: coverFile,
                          isBlankCdr: album.isBurnedCd && coverFile == null,
                        ),
                        const SizedBox(width: BurnSpace.s150),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                track.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: BurnColors.textPrimary,
                                ),
                              ),
                              const SizedBox(height: BurnSpace.s025),
                              Text(
                                '${album.artistName} • ${album.title}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: BurnSpace.s050),
                        if (state.isLoading)
                          const SizedBox(
                            width: BurnTouch.minTarget,
                            height: BurnTouch.minTarget,
                            child: Center(
                              child: SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: BurnColors.laserAmber,
                                ),
                              ),
                            ),
                          )
                        else
                          IconButton(
                            key: const Key('mini_player_play_pause'),
                            tooltip: state.isPlaying ? 'Pause' : 'Play',
                            constraints: const BoxConstraints(
                              minWidth: BurnTouch.minTarget,
                              minHeight: BurnTouch.minTarget,
                            ),
                            onPressed: () {
                              BurnHaptics.tap();
                              onTogglePlayPause();
                            },
                            icon: Icon(
                              state.isPlaying
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              size: 24,
                              color: BurnColors.textPrimary,
                            ),
                          ),
                        IconButton(
                          key: const Key('mini_player_next'),
                          tooltip: 'Next track',
                          constraints: const BoxConstraints(
                            minWidth: BurnTouch.minTarget,
                            minHeight: BurnTouch.minTarget,
                          ),
                          onPressed: state.hasNext
                              ? () {
                                  BurnHaptics.tap();
                                  onSkipNext();
                                }
                              : null,
                          icon: Icon(
                            Icons.skip_next_rounded,
                            size: 22,
                            color: state.hasNext
                                ? BurnColors.textPrimary
                                : BurnColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                // Ultra-thin deck progress line along bottom edge
                LinearProgressIndicator(
                  value: state.progress,
                  minHeight: 2,
                  backgroundColor: BurnColors.cabinetHairline,
                  valueColor: const AlwaysStoppedAnimation<Color>(
                    BurnColors.laserAmber,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (!applyBottomSafeArea) return bar;
    return SafeArea(top: false, child: bar);
  }
}
