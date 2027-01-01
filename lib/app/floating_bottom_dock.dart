import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';

import '../core/theme/theme.dart';
import '../features/player/domain/playback_state.dart';
import '../features/player/presentation/mini_player_bar.dart';

/// Compact-viewport floating icon-only bottom navigation pill paired with the
/// scroll-morphing [MiniPlayerBarView] / [MiniPlayerDockedOrb].
class FloatingBottomDock extends StatelessWidget {
  const FloatingBottomDock({
    super.key,
    required this.showBottomNav,
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.playback,
    required this.isCollapsed,
    required this.onTogglePlayPause,
    required this.onSkipPrevious,
    required this.onSkipNext,
    required this.onOpenNowPlaying,
    this.coverFile,
  });

  final bool showBottomNav;
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final BurnPlaybackState playback;
  final File? coverFile;
  final bool isCollapsed;
  final VoidCallback onTogglePlayPause;
  final VoidCallback onSkipPrevious;
  final VoidCallback onSkipNext;
  final VoidCallback onOpenNowPlaying;

  @override
  Widget build(BuildContext context) {
    final hasTrack = playback.hasTrack;
    if (!showBottomNav && !hasTrack) {
      return const SizedBox.shrink();
    }

    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final morphDuration = disableAnimations
        ? Duration.zero
        : const Duration(milliseconds: 280);
    final showExpandedBar = hasTrack && !isCollapsed;
    final showOrb = hasTrack && isCollapsed;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.only(bottom: BurnLayout.floatingNavBottomGap),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (hasTrack)
              IgnorePointer(
                ignoring: !showExpandedBar,
                child: AnimatedSize(
                  duration: morphDuration,
                  curve: BurnMotion.emphasizedCurve,
                  alignment: Alignment.bottomRight,
                  clipBehavior: Clip.none,
                  child: AnimatedOpacity(
                    duration: morphDuration,
                    curve: BurnMotion.emphasizedCurve,
                    opacity: showExpandedBar ? 1.0 : 0.0,
                    child: AnimatedSlide(
                      duration: morphDuration,
                      curve: BurnMotion.emphasizedCurve,
                      offset: showExpandedBar
                          ? Offset.zero
                          : const Offset(0.08, 0.35),
                      child: showExpandedBar
                          ? MiniPlayerBarView(
                              state: playback,
                              coverFile: coverFile,
                              onTogglePlayPause: onTogglePlayPause,
                              onSkipPrevious: onSkipPrevious,
                              onSkipNext: onSkipNext,
                              onTap: onOpenNowPlaying,
                              applyBottomSafeArea: false,
                            )
                          : const SizedBox(width: double.infinity, height: 0),
                    ),
                  ),
                ),
              ),
            if (showBottomNav || showOrb)
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: showBottomNav ? BurnSpace.s150 : BurnSpace.s200,
                ),
                child: Row(
                  mainAxisAlignment: showBottomNav
                      ? MainAxisAlignment.center
                      : MainAxisAlignment.end,
                  children: [
                    if (showBottomNav)
                      _FloatingNavPill(
                        selectedIndex: selectedIndex,
                        onDestinationSelected: onDestinationSelected,
                        duration: disableAnimations
                            ? Duration.zero
                            : const Duration(milliseconds: 220),
                      ),
                    if (hasTrack)
                      IgnorePointer(
                        ignoring: !showOrb,
                        child: AnimatedSize(
                          duration: morphDuration,
                          curve: BurnMotion.emphasizedCurve,
                          alignment: Alignment.centerLeft,
                          clipBehavior: Clip.none,
                          child: showOrb
                              ? Padding(
                                  padding: EdgeInsets.only(
                                    left: showBottomNav ? BurnSpace.s150 : 0,
                                  ),
                                  child: AnimatedScale(
                                    duration: morphDuration,
                                    curve: BurnMotion.emphasizedCurve,
                                    scale: showOrb ? 1.0 : 0.65,
                                    child: AnimatedOpacity(
                                      duration: morphDuration,
                                      curve: BurnMotion.emphasizedCurve,
                                      opacity: showOrb ? 1.0 : 0.0,
                                      child: MiniPlayerDockedOrb(
                                        state: playback,
                                        coverFile: coverFile,
                                        onTap: onOpenNowPlaying,
                                        onLongPress: onTogglePlayPause,
                                      ),
                                    ),
                                  ),
                                )
                              : const SizedBox.shrink(),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _FloatingNavPill extends StatelessWidget {
  const _FloatingNavPill({
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.duration,
  });

  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('floating_nav_bar'),
      height: BurnLayout.floatingNavHeight,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(BurnRadius.pill),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.45),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(BurnRadius.pill),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Container(
            padding: const EdgeInsets.symmetric(
              horizontal: BurnSpace.s075,
              vertical: BurnSpace.s075,
            ),
            decoration: BoxDecoration(
              color: BurnColors.cabinetElevated.withValues(alpha: 0.88),
              borderRadius: BorderRadius.circular(BurnRadius.pill),
              border: Border.all(color: BurnColors.jewelRim),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _FloatingNavItem(
                  key: const Key('nav_shelf_btn'),
                  label: 'Shelf',
                  icon: Icons.album_outlined,
                  selectedIcon: Icons.album_rounded,
                  selected: selectedIndex == 0,
                  duration: duration,
                  onTap: () => onDestinationSelected(0),
                ),
                const SizedBox(width: BurnSpace.s050),
                _FloatingNavItem(
                  key: const Key('shelf_playlists_btn'),
                  label: 'Playlists',
                  icon: Icons.queue_music_outlined,
                  selectedIcon: Icons.queue_music_rounded,
                  selected: selectedIndex == 1,
                  duration: duration,
                  onTap: () => onDestinationSelected(1),
                ),
                const SizedBox(width: BurnSpace.s050),
                _FloatingNavItem(
                  key: const Key('shelf_receive_cd_btn'),
                  label: 'Receive',
                  icon: Icons.wifi_tethering_rounded,
                  selectedIcon: Icons.wifi_tethering_rounded,
                  selected: selectedIndex == 2,
                  duration: duration,
                  onTap: () => onDestinationSelected(2),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FloatingNavItem extends StatelessWidget {
  const _FloatingNavItem({
    super.key,
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.selected,
    required this.duration,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final bool selected;
  final Duration duration;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: Tooltip(
        message: label,
        child: PressableScale(
          pressedScale: 0.92,
          child: Material(
            type: MaterialType.transparency,
            borderRadius: BorderRadius.circular(BurnRadius.pill),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              borderRadius: BorderRadius.circular(BurnRadius.pill),
              onTap: onTap,
              child: AnimatedContainer(
                duration: duration,
                curve: BurnMotion.emphasizedCurve,
                width: 58,
                height: BurnTouch.minTarget,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: selected
                      ? BurnColors.laserAmber.withValues(alpha: 0.16)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(BurnRadius.pill),
                  border: Border.all(
                    color: selected
                        ? BurnColors.laserAmber.withValues(alpha: 0.35)
                        : Colors.transparent,
                  ),
                ),
                child: Icon(
                  selected ? selectedIcon : icon,
                  size: selected ? 24 : 23,
                  color: selected
                      ? BurnColors.laserAmber
                      : BurnColors.textSecondary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
