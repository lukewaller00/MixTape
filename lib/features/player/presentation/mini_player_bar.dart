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
  });

  final BurnPlaybackState state;
  final VoidCallback onTogglePlayPause;
  final VoidCallback onSkipNext;
  final VoidCallback onTap;
  final File? coverFile;

  @override
  Widget build(BuildContext context) {
    final track = state.currentTrack;
    final album = state.album;
    if (!state.hasTrack || track == null || album == null) {
      return const SizedBox.shrink();
    }

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
        child: Material(
          color: BurnColors.cabinetElevated,
          borderRadius: BorderRadius.circular(16),
          elevation: 8,
          shadowColor: Colors.black.withValues(alpha: 0.7),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: const Key('mini_player_bar'),
            onTap: () {
              BurnHaptics.tap();
              onTap();
            },
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: BurnColors.cabinetBorder),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Ultra-thin deck progress line along top edge
                  LinearProgressIndicator(
                    value: state.progress,
                    minHeight: 2.5,
                    backgroundColor: BurnColors.cabinetHairline,
                    valueColor: const AlwaysStoppedAnimation<Color>(
                      BurnColors.laserAmber,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 9,
                    ),
                    child: Row(
                      children: [
                        SpinningCdDisc(
                          size: 42,
                          isSpinning: state.isPlaying,
                          coverFile: coverFile,
                          isBlankCdr: album.isBurnedCd && coverFile == null,
                        ),
                        const SizedBox(width: 12),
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
                                  fontWeight: FontWeight.w700,
                                  color: BurnColors.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${album.artistName} • ${album.title}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: BurnColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 4),
                        if (state.isLoading)
                          const SizedBox(
                            width: 40,
                            height: 40,
                            child: Center(
                              child: SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.2,
                                  color: BurnColors.laserAmber,
                                ),
                              ),
                            ),
                          )
                        else
                          IconButton(
                            key: const Key('mini_player_play_pause'),
                            tooltip: state.isPlaying ? 'Pause' : 'Play',
                            onPressed: () {
                              BurnHaptics.tap();
                              onTogglePlayPause();
                            },
                            icon: Icon(
                              state.isPlaying
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              size: 28,
                              color: BurnColors.textPrimary,
                            ),
                          ),
                        IconButton(
                          key: const Key('mini_player_next'),
                          tooltip: 'Next track',
                          onPressed: state.hasNext
                              ? () {
                                  BurnHaptics.tap();
                                  onSkipNext();
                                }
                              : null,
                          icon: Icon(
                            Icons.skip_next_rounded,
                            size: 24,
                            color: state.hasNext
                                ? BurnColors.textPrimary
                                : BurnColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
