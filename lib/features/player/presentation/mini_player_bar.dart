import 'dart:io';
import 'dart:math' as math;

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
    this.onSkipPrevious,
    this.coverFile,
    this.applyBottomSafeArea = true,
  });

  final BurnPlaybackState state;
  final VoidCallback onTogglePlayPause;
  final VoidCallback? onSkipPrevious;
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

    final canSkipPrevious = state.hasPrevious && onSkipPrevious != null;

    final bar = Padding(
      padding: const EdgeInsets.fromLTRB(
        BurnSpace.s150,
        BurnSpace.s0,
        BurnSpace.s150,
        BurnSpace.s100,
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(BurnRadius.md),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.42),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ],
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
                        horizontal: BurnSpace.s125,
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
                          const SizedBox(width: BurnSpace.s125),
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
                          IconButton(
                            key: const Key('mini_player_prev'),
                            tooltip: 'Previous track',
                            padding: EdgeInsets.zero,
                            visualDensity: VisualDensity.compact,
                            constraints: const BoxConstraints(
                              minWidth: 40,
                              minHeight: BurnTouch.minTarget,
                            ),
                            onPressed: canSkipPrevious
                                ? () {
                                    BurnHaptics.tap();
                                    onSkipPrevious!();
                                  }
                                : null,
                            icon: Icon(
                              Icons.skip_previous_rounded,
                              size: 22,
                              color: canSkipPrevious
                                  ? BurnColors.textPrimary
                                  : BurnColors.textMuted,
                            ),
                          ),
                          if (state.isLoading)
                            const SizedBox(
                              width: 42,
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
                              padding: EdgeInsets.zero,
                              visualDensity: VisualDensity.compact,
                              constraints: const BoxConstraints(
                                minWidth: 42,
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
                            padding: EdgeInsets.zero,
                            visualDensity: VisualDensity.compact,
                            constraints: const BoxConstraints(
                              minWidth: 40,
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
      ),
    );

    if (!applyBottomSafeArea) return bar;
    return SafeArea(top: false, child: bar);
  }
}

/// Compact circular album-cover icon docked beside the floating navigation pill
/// when scrolling down collapses [MiniPlayerBarView].
class MiniPlayerDockedOrb extends StatelessWidget {
  const MiniPlayerDockedOrb({
    super.key,
    required this.state,
    required this.onTap,
    this.onLongPress,
    this.coverFile,
  });

  final BurnPlaybackState state;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final File? coverFile;

  @override
  Widget build(BuildContext context) {
    final track = state.currentTrack;
    final album = state.album;
    if (!state.hasTrack || track == null || album == null) {
      return const SizedBox.shrink();
    }

    const orbSize = BurnLayout.floatingNavHeight;
    const artSize = 52.0;

    return Semantics(
      button: true,
      label: 'Now Playing: ${track.title} by ${album.artistName}',
      child: Tooltip(
        message: 'Now Playing: ${track.title}',
        child: PressableScale(
          pressedScale: 0.92,
          child: Container(
            key: const Key('mini_player_docked_orb'),
            width: orbSize,
            height: orbSize,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: BurnColors.cabinetElevated.withValues(alpha: 0.92),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.45),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Material(
              type: MaterialType.transparency,
              shape: const CircleBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () {
                  BurnHaptics.tap();
                  onTap();
                },
                onLongPress: onLongPress == null
                    ? null
                    : () {
                        BurnHaptics.tap();
                        onLongPress!();
                      },
                child: CustomPaint(
                  painter: _OrbProgressRingPainter(
                    progress: state.progress,
                    trackColor: BurnColors.jewelRim,
                    progressColor: BurnColors.laserAmber,
                    strokeWidth: 2.5,
                  ),
                  child: Center(
                    child: ClipOval(
                      child: SizedBox(
                        width: artSize,
                        height: artSize,
                        child: JewelCaseArt(
                          albumTitle: album.title,
                          artistName: album.artistName,
                          coverFile: coverFile,
                          isBurnedCd: false,
                          size: artSize,
                          borderRadius: BurnRadius.pill,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _OrbProgressRingPainter extends CustomPainter {
  const _OrbProgressRingPainter({
    required this.progress,
    required this.trackColor,
    required this.progressColor,
    required this.strokeWidth,
  });

  final double progress;
  final Color trackColor;
  final Color progressColor;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawCircle(center, radius, trackPaint);

    final clamped = progress.clamp(0.0, 1.0);
    if (clamped > 0.001) {
      final progressPaint = Paint()
        ..color = progressColor
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = strokeWidth;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -math.pi / 2,
        2 * math.pi * clamped,
        false,
        progressPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _OrbProgressRingPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.trackColor != trackColor ||
      oldDelegate.progressColor != progressColor ||
      oldDelegate.strokeWidth != strokeWidth;
}
