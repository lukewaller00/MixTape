import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'album_palette.dart';
import 'burn_tokens.dart';

/// Shared Hero tag matching a Shelf album cover card to its Album Detail header.
String albumCoverHeroTag(String albumId) => 'album_cover_$albumId';

/// Arc rect tween giving album cover expansion a natural, fluid trajectory.
RectTween burnCoverRectTween(Rect? begin, Rect? end) =>
    MaterialRectArcTween(begin: begin, end: end);

/// Centralized motion timings and curves for BurnDrop's transitions and
/// tactile micro-interactions.
abstract final class BurnMotion {
  static const Duration albumHeroDuration = Duration(milliseconds: 340);
  static const Duration albumHeroReverseDuration = Duration(milliseconds: 280);
  static const Duration nowPlayingDuration = Duration(milliseconds: 320);
  static const Duration nowPlayingReverseDuration = Duration(milliseconds: 260);
  static const Duration modalDuration = Duration(milliseconds: 260);
  static const Duration modalReverseDuration = Duration(milliseconds: 220);
  static const Duration tabDuration = Duration(milliseconds: 180);
  static const Duration pressDuration = Duration(milliseconds: 110);

  static const Curve emphasizedCurve = Curves.easeOutCubic;
  static const Curve exitCurve = Curves.easeInCubic;
}

/// Subtle tactile scale compression on pointer down that never interferes with
/// `InkWell` / `GestureDetector` tap or long-press arenas.
class PressableScale extends StatefulWidget {
  const PressableScale({
    super.key,
    required this.child,
    this.pressedScale = 0.96,
    this.duration = BurnMotion.pressDuration,
  });

  final Widget child;
  final double pressedScale;
  final Duration duration;

  @override
  State<PressableScale> createState() => _PressableScaleState();
}

class _PressableScaleState extends State<PressableScale> {
  bool _pressed = false;

  void _setPressed(bool next) {
    if (_pressed == next || !mounted) return;
    setState(() => _pressed = next);
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return widget.child;
    }
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _setPressed(true),
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      child: AnimatedScale(
        scale: _pressed ? widget.pressedScale : 1.0,
        duration: widget.duration,
        curve: BurnMotion.emphasizedCurve,
        child: widget.child,
      ),
    );
  }
}

/// Custom Hero flight shuttle morphing an album cover smoothly between its
/// rounded Shelf card frame and the edge-to-edge Album Detail header.
HeroFlightShuttleBuilder buildAlbumCoverFlightShuttle({
  required String albumTitle,
  required String artistName,
  required File? coverFile,
  required AlbumVisualPalette palette,
}) {
  return (
    BuildContext flightContext,
    Animation<double> animation,
    HeroFlightDirection flightDirection,
    BuildContext fromHeroContext,
    BuildContext toHeroContext,
  ) {
    return AnimatedBuilder(
      animation: animation,
      builder: (context, _) {
        final rawT = animation.value.clamp(0.0, 1.0);
        final t = flightDirection == HeroFlightDirection.push
            ? Curves.easeOutCubic.transform(rawT)
            : Curves.easeInOutCubic.transform(rawT);
        final radius = BorderRadius.lerp(
              BorderRadius.circular(BurnRadius.sm),
              BorderRadius.zero,
              t,
            ) ??
            BorderRadius.zero;
        final shadowStrength = math.sin(rawT * math.pi);

        return Material(
          type: MaterialType.transparency,
          child: DecoratedBox(
            key: const Key('album_cover_hero_shuttle'),
            decoration: BoxDecoration(
              borderRadius: radius,
              boxShadow: shadowStrength > 0.01
                  ? [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: 0.42 * shadowStrength,
                        ),
                        blurRadius: 24 * shadowStrength,
                        offset: Offset(0, 10 * shadowStrength),
                      ),
                    ]
                  : const [],
            ),
            child: ClipRRect(
              borderRadius: radius,
              child: FullBleedAlbumArtwork(
                albumTitle: albumTitle,
                artistName: artistName,
                coverFile: coverFile,
                palette: palette,
                showDiscAccent: false,
              ),
            ),
          ),
        );
      },
    );
  };
}

/// Fluid transition for Album Detail: softly fades the backdrop while the
/// Hero album cover expands at full opacity from the clicked Shelf card.
CustomTransitionPage<T> buildAlbumDetailTransitionPage<T>({
  required LocalKey key,
  required Widget child,
}) {
  return CustomTransitionPage<T>(
    key: key,
    child: child,
    transitionDuration: BurnMotion.albumHeroDuration,
    reverseTransitionDuration: BurnMotion.albumHeroReverseDuration,
    transitionsBuilder: (context, animation, secondaryAnimation, pageChild) {
      if (MediaQuery.disableAnimationsOf(context)) return pageChild;
      final fade = CurvedAnimation(
        parent: animation,
        curve: const Interval(0.0, 0.72, curve: BurnMotion.emphasizedCurve),
        reverseCurve: const Interval(0.0, 0.65, curve: BurnMotion.exitCurve),
      );
      return FadeTransition(opacity: fade, child: pageChild);
    },
  );
}

/// Fluid upward sheet-like entrance for Now Playing.
CustomTransitionPage<T> buildNowPlayingTransitionPage<T>({
  required LocalKey key,
  required Widget child,
}) {
  return CustomTransitionPage<T>(
    key: key,
    child: child,
    transitionDuration: BurnMotion.nowPlayingDuration,
    reverseTransitionDuration: BurnMotion.nowPlayingReverseDuration,
    transitionsBuilder: (context, animation, secondaryAnimation, pageChild) {
      if (MediaQuery.disableAnimationsOf(context)) return pageChild;
      final curved = CurvedAnimation(
        parent: animation,
        curve: BurnMotion.emphasizedCurve,
        reverseCurve: BurnMotion.exitCurve,
      );
      final slide = Tween<Offset>(
        begin: const Offset(0, 0.12),
        end: Offset.zero,
      ).animate(curved);
      return FadeTransition(
        opacity: curved,
        child: SlideTransition(position: slide, child: pageChild),
      );
    },
  );
}

/// Gentle fade + scale transition for secondary studio, playlist, and burn routes.
CustomTransitionPage<T> buildModalFadeScaleTransitionPage<T>({
  required LocalKey key,
  required Widget child,
}) {
  return CustomTransitionPage<T>(
    key: key,
    child: child,
    transitionDuration: BurnMotion.modalDuration,
    reverseTransitionDuration: BurnMotion.modalReverseDuration,
    transitionsBuilder: (context, animation, secondaryAnimation, pageChild) {
      if (MediaQuery.disableAnimationsOf(context)) return pageChild;
      final curved = CurvedAnimation(
        parent: animation,
        curve: BurnMotion.emphasizedCurve,
        reverseCurve: BurnMotion.exitCurve,
      );
      final scale = Tween<double>(begin: 0.96, end: 1.0).animate(curved);
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(scale: scale, child: pageChild),
      );
    },
  );
}

/// Fast crisp cross-fade for switching between root navigation tabs.
CustomTransitionPage<T> buildTabFadeTransitionPage<T>({
  required LocalKey key,
  required Widget child,
}) {
  return CustomTransitionPage<T>(
    key: key,
    child: child,
    transitionDuration: BurnMotion.tabDuration,
    reverseTransitionDuration: BurnMotion.tabDuration,
    transitionsBuilder: (context, animation, secondaryAnimation, pageChild) {
      if (MediaQuery.disableAnimationsOf(context)) return pageChild;
      final curved = CurvedAnimation(
        parent: animation,
        curve: BurnMotion.emphasizedCurve,
        reverseCurve: BurnMotion.exitCurve,
      );
      return FadeTransition(opacity: curved, child: pageChild);
    },
  );
}
