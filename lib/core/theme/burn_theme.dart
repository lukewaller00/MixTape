import 'package:flutter/material.dart';

import 'burn_tokens.dart';

/// Tactile stereo-cabinet, smoked-acrylic jewel case, and iridescent CD-R
/// color tokens for BurnDrop (`docs/PRD.md` §5).
abstract final class BurnColors {
  // Obsidian Studio dark backdrop & surfaces
  static const Color cabinetBg = Color(0xFF09090B);
  static const Color cabinetSurface = Color(0xFF111114);
  static const Color cabinetElevated = Color(0xFF18181D);
  static const Color cabinetSurfaceAlt = Color(0xFF202027);
  static const Color cabinetBorder = Color(0xFF23232B);
  static const Color cabinetHairline = Color(0xFF1B1B22);

  // Acrylic jewel-case bevels
  static const Color jewelHighlight = Color(0x2EFFFFFF);
  static const Color jewelRim = Color(0x18FFFFFF);
  static const Color jewelHingeBg = Color(0xFF0E0E12);
  static const Color jewelHingeRidge = Color(0xFF24242D);

  // Crisp high-contrast ink (textMuted lightened to >=5.2:1 on cabinetBg)
  static const Color textPrimary = Color(0xFFF4F4F5);
  static const Color textSecondary = Color(0xFF9E9EA9);
  static const Color textMuted = Color(0xFF848494);

  // Hero CD-R laser & proximity accents
  static const Color laserAmber = Color(0xFFFF682C);
  static const Color laserAmberBright = Color(0xFFFF944D);
  static const Color laserAmberDim = Color(0x29FF682C);
  static const Color laserCyan = Color(0xFF34E2D0);
  static const Color laserCyanDim = Color(0x2234E2D0);

  // Metallic CD-R iridescent highlights
  static const Color cdSilverLight = Color(0xFFEAEEF5);
  static const Color cdSilverMid = Color(0xFFA4AEBD);
  static const Color cdSilverDark = Color(0xFF565E6E);
  static const Color cdPrismCyan = Color(0xFF4CEEE0);
  static const Color cdPrismViolet = Color(0xFF9B87F5);
  static const Color cdPrismPink = Color(0xFFFF6BB5);
  static const Color cdPrismGold = Color(0xFFFFD17A);

  // Semantic states
  static const Color statusSuccess = Color(0xFF34D399);
  static const Color statusWarning = Color(0xFFFBBF24);
  static const Color statusError = Color(0xFFFF4D6A);
}

/// Reusable physical-media gradients for jewel cases, CD-Rs, and burn rings.
abstract final class BurnGradients {
  static const LinearGradient cdrMetallicSheen = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [
      Color(0xFF2A2E3A),
      Color(0xFF394657),
      Color(0xFF2F2844),
      Color(0xFF1F383C),
      Color(0xFF232630),
    ],
    stops: [0.0, 0.28, 0.56, 0.80, 1.0],
  );

  static const LinearGradient cdrBadgePill = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [
      Color(0xFFE7ECF4),
      Color(0xFFA6E9E4),
      Color(0xFFCBB6FF),
      Color(0xFFE6C8DD),
    ],
  );

  static const LinearGradient heroBurnCta = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [
      Color(0xFFFF7A36),
      Color(0xFFFF5722),
    ],
  );

  static const LinearGradient receiveCta = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [
      Color(0xFF223C40),
      Color(0xFF182A30),
    ],
  );

  static const LinearGradient jewelGloss = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [
      Color(0x28FFFFFF),
      Color(0x0AFFFFFF),
      Color(0x00FFFFFF),
      Color(0x10FFFFFF),
    ],
    stops: [0.0, 0.25, 0.55, 1.0],
  );
}

/// Tactile typography styles with tabular digits for deck readouts.
abstract final class BurnTextStyles {
  static const List<FontFeature> tabular = [FontFeature.tabularFigures()];

  static const TextStyle rackLabel = TextStyle(
    fontSize: 11,
    fontWeight: FontWeight.w700,
    letterSpacing: 1.5,
    color: BurnColors.textSecondary,
  );

  static const TextStyle deckReadout = TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.4,
    color: BurnColors.textPrimary,
    fontFeatures: tabular,
  );

  static const TextStyle deckReadoutMuted = TextStyle(
    fontSize: 12,
    fontWeight: FontWeight.w500,
    letterSpacing: 0.3,
    color: BurnColors.textSecondary,
    fontFeatures: tabular,
  );

  static const TextStyle sasCode = TextStyle(
    fontSize: 22,
    fontWeight: FontWeight.w800,
    letterSpacing: 4.5,
    color: BurnColors.laserCyan,
    fontFeatures: tabular,
  );
}

/// Application-wide Material 3 dark stereo-cabinet theme for BurnDrop.
abstract final class BurnTheme {
  static ThemeData dark() {
    const colorScheme = ColorScheme.dark(
      primary: BurnColors.laserAmber,
      onPrimary: Color(0xFF1A0900),
      primaryContainer: Color(0xFF3E1C0E),
      onPrimaryContainer: Color(0xFFFFD8C4),
      secondary: BurnColors.laserCyan,
      onSecondary: Color(0xFF00201E),
      secondaryContainer: BurnColors.cabinetSurfaceAlt,
      onSecondaryContainer: BurnColors.textPrimary,
      tertiary: BurnColors.cdPrismViolet,
      onTertiary: Color(0xFF170B33),
      surface: BurnColors.cabinetSurface,
      onSurface: BurnColors.textPrimary,
      surfaceContainerLowest: BurnColors.cabinetBg,
      surfaceContainerLow: BurnColors.cabinetSurface,
      surfaceContainer: BurnColors.cabinetElevated,
      surfaceContainerHigh: BurnColors.cabinetSurfaceAlt,
      surfaceContainerHighest: Color(0xFF2D2D3A),
      onSurfaceVariant: BurnColors.textSecondary,
      outline: BurnColors.cabinetBorder,
      outlineVariant: BurnColors.cabinetHairline,
      error: BurnColors.statusError,
      onError: Color(0xFF2A000A),
    );

    final base = ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: BurnColors.cabinetBg,
    );

    final semanticTextTheme = base.textTheme
        .copyWith(
          headlineMedium: const TextStyle(
            fontSize: 28,
            fontWeight: FontWeight.w800,
            height: 1.14,
            letterSpacing: -0.6,
            color: BurnColors.textPrimary,
          ),
          headlineSmall: const TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w800,
            height: 1.17,
            letterSpacing: -0.5,
            color: BurnColors.textPrimary,
          ),
          titleLarge: const TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            height: 1.20,
            letterSpacing: -0.3,
            color: BurnColors.textPrimary,
          ),
          titleMedium: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            height: 1.25,
            letterSpacing: -0.2,
            color: BurnColors.textPrimary,
          ),
          bodyLarge: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w500,
            height: 1.33,
            letterSpacing: 0.0,
            color: BurnColors.textPrimary,
          ),
          bodyMedium: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w400,
            height: 1.43,
            letterSpacing: 0.0,
            color: BurnColors.textPrimary,
          ),
          bodySmall: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            height: 1.33,
            letterSpacing: 0.1,
            color: BurnColors.textSecondary,
          ),
          labelSmall: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            height: 1.20,
            letterSpacing: 1.2,
            color: BurnColors.textSecondary,
          ),
        )
        .apply(
          bodyColor: BurnColors.textPrimary,
          displayColor: BurnColors.textPrimary,
        );

    return base.copyWith(
      textTheme: semanticTextTheme,
      appBarTheme: const AppBarTheme(
        backgroundColor: BurnColors.cabinetBg,
        foregroundColor: BurnColors.textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
          color: BurnColors.textPrimary,
        ),
      ),
      cardTheme: CardThemeData(
        color: BurnColors.cabinetSurface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(BurnRadius.md),
          side: const BorderSide(color: BurnColors.cabinetBorder),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: BurnColors.cabinetElevated,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(BurnRadius.lg),
          side: const BorderSide(color: BurnColors.cabinetBorder),
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: BurnColors.cabinetSurface,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        dragHandleColor: BurnColors.cabinetBorder,
        clipBehavior: Clip.antiAlias,
        constraints: BoxConstraints(maxWidth: BurnLayout.sheetMaxWidth),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(BurnRadius.lg),
          ),
          side: BorderSide(color: BurnColors.cabinetBorder),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: BurnLayout.navBarHeight,
        backgroundColor: BurnColors.cabinetSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        indicatorColor: BurnColors.laserAmber.withValues(alpha: 0.16),
        indicatorShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(BurnRadius.pill),
        ),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return const IconThemeData(color: BurnColors.laserAmber, size: 22);
          }
          return const IconThemeData(color: BurnColors.textMuted, size: 22);
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.1,
              color: BurnColors.textPrimary,
            );
          }
          return const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w500,
            letterSpacing: 0.1,
            color: BurnColors.textMuted,
          );
        }),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: BurnColors.cabinetSurface,
        indicatorColor: BurnColors.laserAmber.withValues(alpha: 0.16),
        indicatorShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(BurnRadius.pill),
        ),
        selectedIconTheme:
            const IconThemeData(color: BurnColors.laserAmber, size: 22),
        unselectedIconTheme:
            const IconThemeData(color: BurnColors.textMuted, size: 22),
        selectedLabelTextStyle: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: BurnColors.textPrimary,
        ),
        unselectedLabelTextStyle: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w500,
          color: BurnColors.textMuted,
        ),
      ),
      // Do NOT hardcode backgroundColor/foregroundColor here so FilledButton
      // uses colorScheme.primary/onPrimary and FilledButton.tonal uses
      // colorScheme.secondaryContainer/onSecondaryContainer cleanly.
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(BurnTouch.minTarget, BurnTouch.minTarget),
          textStyle: const TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 14,
            letterSpacing: 0.1,
          ),
          padding: const EdgeInsets.symmetric(
            horizontal: BurnSpace.s250,
            vertical: BurnSpace.s150,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(BurnRadius.sm),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(BurnTouch.minTarget, BurnTouch.minTarget),
          foregroundColor: BurnColors.textPrimary,
          backgroundColor: BurnColors.cabinetElevated.withValues(alpha: 0.5),
          side: const BorderSide(color: BurnColors.cabinetBorder),
          textStyle: const TextStyle(
            fontWeight: FontWeight.w600,
            fontSize: 14,
          ),
          padding: const EdgeInsets.symmetric(
            horizontal: BurnSpace.s200,
            vertical: BurnSpace.s150,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(BurnRadius.sm),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(BurnTouch.minTarget, BurnTouch.minTarget),
          foregroundColor: BurnColors.laserCyan,
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return BurnColors.cabinetBg;
          }
          return BurnColors.textSecondary;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return BurnColors.laserAmber;
          }
          return BurnColors.cabinetSurfaceAlt;
        }),
      ),
      sliderTheme: const SliderThemeData(
        activeTrackColor: BurnColors.laserAmber,
        inactiveTrackColor: BurnColors.cabinetBorder,
        thumbColor: BurnColors.textPrimary,
        overlayColor: BurnColors.laserAmberDim,
        trackHeight: 3,
        thumbShape: RoundSliderThumbShape(enabledThumbRadius: 6),
      ),
      dividerTheme: const DividerThemeData(
        color: BurnColors.cabinetHairline,
        thickness: 1,
        space: 1,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: BurnColors.cabinetElevated,
        contentTextStyle: const TextStyle(color: BurnColors.textPrimary),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: BurnColors.cabinetBorder),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: BurnColors.cabinetBg,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: BurnColors.cabinetBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: BurnColors.cabinetBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: BurnColors.laserCyan, width: 1.5),
        ),
      ),
    );
  }
}
