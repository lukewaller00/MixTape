import 'package:flutter/material.dart';

/// Semantic spacing ladder anchored to an 8dp base unit (`space.100`) with a
/// 4dp micro-grid and justified optical micro-steps (`2`, `6`, `10dp`),
/// synthesizing Atlassian Spacing, IBM Carbon Spacing, and Microsoft Fluent 2.
abstract final class BurnSpace {
  // Micro / component spacing (internal padding, icon-label gaps, tight groups)
  static const double s0 = 0;
  static const double s025 = 2; // optical hairline / badge compensation
  static const double s050 = 4; // tight inline / stacked meta
  static const double s075 = 6; // optical icon-to-label / pill vertical
  static const double s100 = 8; // base unit, small gaps
  static const double s125 = 10; // optical control pairing only
  static const double s150 = 12; // form gaps, compact gutters
  static const double s200 = 16; // standard padding, compact page margins

  // Macro / layout spacing (sections, gutters, pane separation, sheet headers)
  static const double s250 = 20; // intermediate modal / hero horizontal rhythm
  static const double s300 = 24; // section breaks, medium/expanded page margins
  static const double s400 = 32; // major vertical bands
  static const double s500 = 40; // hero breathing room
  static const double s600 = 48; // touch target minimum & structural rhythm
  static const double s800 = 64; // nav bar height / large empty-state anchor
}

/// 5-step studio corner radius scale.
abstract final class BurnRadius {
  static const double xs = 8; // thumbnails, compact tags, segmented inner
  static const double sm = 12; // buttons, inputs, jewel cases, list items
  static const double md = 16; // cards, mini-player, radar panels, waveform box
  static const double lg = 24; // dialogs, modal bottom sheets (top corners)
  static const double pill = 999; // status chips, pills, circular controls
}

/// Ergonomic touch-target constants (Material 3 `>=48dp`, exceeding Apple HIG `>=44pt`).
abstract final class BurnTouch {
  static const double minTarget = 48;
  static const double scrubberHitW = 44; // invisible A–Z spine hit strip
  static const double scrubberBarW = 24; // sleek visual pill inside hit strip
}

/// Material 3 window size classes (`compact`, `medium`, `expanded`).
enum WindowClass { compact, medium, expanded }

/// Responsive breakpoints & wide-viewport caps (Material 3 + Ant Design).
abstract final class BurnBreakpoints {
  static const double compactMax = 599; // <600dp: bottom NavigationBar
  static const double mediumMax = 839; // 600–839dp: NavigationRail
  static const double expandedMin = 840; // >=840dp: extended NavigationRail

  static WindowClass of(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    if (width <= compactMax) return WindowClass.compact;
    if (width <= mediumMax) return WindowClass.medium;
    return WindowClass.expanded;
  }

  static double pageMargin(BuildContext context) =>
      of(context) == WindowClass.compact ? BurnSpace.s200 : BurnSpace.s300;
}

/// Shared layout geometry & safe-area-aware clearance helpers.
abstract final class BurnLayout {
  static const double navBarHeight = 64;
  static const double floatingNavHeight = 60;
  static const double floatingNavBottomGap = 12;
  static const double miniPlayerHeight = 76;
  static const double sheetMaxWidth = 560;
  static const double dialogMaxWidth = 420;
  static const double readingMaxWidth = 640;
  static const double miniPlayerMaxWidth = 520;

  /// Bottom scroll clearance for content rendered behind the docked mini-player
  /// and optional floating icon-only bottom navigation bar.
  static double miniPlayerClearance(
    BuildContext context, {
    required bool hasTrack,
    bool includeFloatingNav = false,
  }) {
    final isCompact = BurnBreakpoints.of(context) == WindowClass.compact;
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final navClearance = (includeFloatingNav && isCompact)
        ? floatingNavHeight + floatingNavBottomGap + BurnSpace.s150
        : 0.0;
    final playerClearance = hasTrack ? miniPlayerHeight + BurnSpace.s200 : 0.0;
    return safeBottom + navClearance + playerClearance;
  }

  /// Safe-area- and keyboard-aware bottom padding for modal sheets.
  static double modalBottomPadding(BuildContext context) {
    return MediaQuery.viewInsetsOf(context).bottom +
        MediaQuery.paddingOf(context).bottom +
        BurnSpace.s300;
  }
}
