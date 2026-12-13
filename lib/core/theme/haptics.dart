import 'package:flutter/services.dart';

/// Tactile haptic patterns matching BurnDrop's physical CD / mixtape rituals.
abstract final class BurnHaptics {
  /// Subtle mechanical click when scrubbing across letters on the A–Z spine.
  static Future<void> spineTick() async {
    try {
      await HapticFeedback.selectionClick();
    } catch (_) {
      // Ignore on unsupported platforms/test bindings.
    }
  }

  /// Light tactile click for buttons and track selections.
  static Future<void> tap() async {
    try {
      await HapticFeedback.lightImpact();
    } catch (_) {}
  }

  /// Magnetic double-pulse when head-to-head proximity locks on.
  static Future<void> lockOnPulse() async {
    try {
      await HapticFeedback.mediumImpact();
      await Future<void>.delayed(const Duration(milliseconds: 90));
      await HapticFeedback.heavyImpact();
    } catch (_) {}
  }

  /// Subtle progress tick as each track finishes burning.
  static Future<void> trackBurned() async {
    try {
      await HapticFeedback.selectionClick();
    } catch (_) {}
  }

  /// Satisfying disc-eject / burn-complete cadence.
  static Future<void> burnComplete() async {
    try {
      await HapticFeedback.mediumImpact();
      await Future<void>.delayed(const Duration(milliseconds: 110));
      await HapticFeedback.lightImpact();
    } catch (_) {}
  }

  /// Alert pulse for errors, pauses, or duplicate prompts.
  static Future<void> alert() async {
    try {
      await HapticFeedback.vibrate();
    } catch (_) {}
  }
}
