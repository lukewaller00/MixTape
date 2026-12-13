import 'package:flutter/material.dart';

/// Tactile stereo-cabinet, smoked-acrylic jewel case, and iridescent CD-R
/// color tokens for BurnDrop (`docs/PRD.md` §5).
abstract final class BurnColors {
  // Stereo-cabinet dark backdrop & surfaces
  static const Color cabinetBg = Color(0xFF0C0C0F);
  static const Color cabinetSurface = Color(0xFF15151B);
  static const Color cabinetElevated = Color(0xFF1E1E27);
  static const Color cabinetSurfaceAlt = Color(0xFF242430);
  static const Color cabinetBorder = Color(0xFF2D2D3A);
  static const Color cabinetHairline = Color(0xFF22222C);

  // Acrylic jewel-case bevels
  static const Color jewelHighlight = Color(0x38FFFFFF);
  static const Color jewelRim = Color(0x1EFFFFFF);
  static const Color jewelHingeBg = Color(0xFF09090C);
  static const Color jewelHingeRidge = Color(0xFF262632);

  // Crisp high-contrast ink
  static const Color textPrimary = Color(0xFFF5F3EE);
  static const Color textSecondary = Color(0xFFA6A4B2);
  static const Color textMuted = Color(0xFF6F6D7C);

  // Hero CD-R laser & proximity accents
  static const Color laserAmber = Color(0xFFFF682C);
  static const Color laserAmberBright = Color(0xFFFF944D);
  static const Color laserAmberDim = Color(0x33FF682C);
  static const Color laserCyan = Color(0xFF3BE8D6);
  static const Color laserCyanDim = Color(0x2B3BE8D6);

  // Metallic CD-R iridescent highlights
  static const Color cdSilverLight = Color(0xFFEAEEF5);
  static const Color cdSilverMid = Color(0xFFA4AEBD);
  static const Color cdSilverDark = Color(0xFF565E6E);
  static const Color cdPrismCyan = Color(0xFF52F5E8);
  static const Color cdPrismViolet = Color(0xFF9C7AFF);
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
      secondaryContainer: Color(0xFF123635),
      onSecondaryContainer: Color(0xFFBDF7F0),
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

    return base.copyWith(
      textTheme: base.textTheme.apply(
        bodyColor: BurnColors.textPrimary,
        displayColor: BurnColors.textPrimary,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: BurnColors.cabinetBg,
        foregroundColor: BurnColors.textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.3,
          color: BurnColors.textPrimary,
        ),
      ),
      cardTheme: CardThemeData(
        color: BurnColors.cabinetSurface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: BurnColors.cabinetBorder),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: BurnColors.cabinetElevated,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: BurnColors.cabinetBorder),
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: BurnColors.cabinetSurface,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        dragHandleColor: BurnColors.cabinetBorder,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          side: BorderSide(color: BurnColors.cabinetBorder),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: BurnColors.laserAmber,
          foregroundColor: const Color(0xFF190A02),
          textStyle: const TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 15,
            letterSpacing: 0.2,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: BurnColors.textPrimary,
          side: const BorderSide(color: BurnColors.cabinetBorder),
          textStyle: const TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 14,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: BurnColors.laserCyan,
          textStyle: const TextStyle(fontWeight: FontWeight.w700),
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
        trackHeight: 4,
        thumbShape: RoundSliderThumbShape(enabledThumbRadius: 7),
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
