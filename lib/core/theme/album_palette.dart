import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'burn_theme.dart';
import 'burn_tokens.dart';

/// Shared deterministic palette table for generated album artwork so thumbnails
/// (`JewelCaseArt`) and the full-bleed Album Detail backdrop always share the
/// exact same color family when no image cover file is present.
const List<List<Color>> kGenerativeCoverPalettes = [
  [Color(0xFF1F2B44), Color(0xFFDF6832), Color(0xFF0E1422)],
  [Color(0xFF1B3A3B), Color(0xFF39D2C0), Color(0xFF0E1B1F)],
  [Color(0xFF33203E), Color(0xFFE65B9E), Color(0xFF160E1F)],
  [Color(0xFF382A1E), Color(0xFFF0B449), Color(0xFF1A120C)],
  [Color(0xFF202542), Color(0xFF7B74FF), Color(0xFF0E1021)],
  [Color(0xFF2C1E26), Color(0xFFFF6B4A), Color(0xFF140D11)],
];

/// Returns `[topGradient, accent, bottomGradient]` deterministically for an
/// album/artist pair.
List<Color> generativeCoverPaletteFor(String albumTitle, String artistName) {
  final seed = (albumTitle.hashCode ^ artistName.hashCode).abs();
  return kGenerativeCoverPalettes[seed % kGenerativeCoverPalettes.length];
}

/// Seamless studio-dark color ramp derived from an album's cover artwork
/// (or its deterministic generative palette when no image file exists).
@immutable
class AlbumVisualPalette {
  const AlbumVisualPalette({
    required this.coverTop,
    required this.coverBottom,
    required this.base,
    required this.deep,
    required this.accent,
    required this.onAccent,
  });

  /// Top gradient color used when rendering fallback full-bleed artwork.
  final Color coverTop;

  /// Bottom gradient color used when rendering fallback full-bleed artwork.
  final Color coverBottom;

  /// Rich studio-dark album wash anchoring the cover fade & button backdrop.
  final Color base;

  /// Deeper continuous hue-matched tint flowing seamlessly behind the tracklist.
  final Color deep;

  /// Cover-derived highlight tint used for primary actions and the active track.
  final Color accent;

  /// High-contrast foreground ink paired automatically with [accent].
  final Color onAccent;

  static final Map<String, AlbumVisualPalette> _cache = {};

  /// Synchronous fallback palette matched exactly to [JewelCaseArt].
  factory AlbumVisualPalette.fromMetadata(
    String albumTitle,
    String artistName,
  ) {
    final p = generativeCoverPaletteFor(albumTitle, artistName);
    return AlbumVisualPalette.fromColors(
      dominant: p[0],
      vibrant: p[1],
      coverTop: p[0],
      coverBottom: p[2],
    );
  }

  /// Builds a legible dark-studio palette ramp from raw dominant & vibrant colors.
  factory AlbumVisualPalette.fromColors({
    required Color dominant,
    Color? vibrant,
    Color? coverTop,
    Color? coverBottom,
  }) {
    final domHsl = HSLColor.fromColor(dominant);
    final vibHsl = HSLColor.fromColor(vibrant ?? dominant);
    final isMono = vibHsl.saturation < 0.08 && domHsl.saturation < 0.08;

    final baseSat = isMono ? 0.04 : domHsl.saturation.clamp(0.24, 0.56);
    final baseLight = domHsl.lightness.clamp(0.14, 0.22);
    final base = domHsl
        .withSaturation(baseSat)
        .withLightness(baseLight)
        .toColor();

    final deep = Color.lerp(base, BurnColors.cabinetBg, 0.58)!;

    final accent = isMono
        ? const Color(0xFFE8E8ED)
        : vibHsl
            .withSaturation(vibHsl.saturation.clamp(0.52, 0.86))
            .withLightness(vibHsl.lightness.clamp(0.54, 0.66))
            .toColor();

    final onAccent = accent.computeLuminance() > 0.38
        ? const Color(0xFF100E0C)
        : const Color(0xFFF6F6F8);

    return AlbumVisualPalette(
      coverTop: coverTop ?? domHsl.withLightness(0.28).toColor(),
      coverBottom: coverBottom ?? deep,
      base: base,
      deep: deep,
      accent: accent,
      onAccent: onAccent,
    );
  }

  /// Downsamples [file] to a 32×32 RGBA buffer and extracts its dominant &
  /// vibrant hue family. Cached per file path + modification time.
  ///
  /// Returns `null` if the file is missing, corrupt, or cannot be decoded.
  static Future<AlbumVisualPalette?> extractFromFile(File file) async {
    try {
      if (!await file.exists()) return null;
      final stat = await file.stat();
      final cacheKey = '${file.path}|${stat.modified.millisecondsSinceEpoch}';
      final cached = _cache[cacheKey];
      if (cached != null) return cached;

      final bytes = await file.readAsBytes();
      final codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: 32,
        targetHeight: 32,
      );
      final frame = await codec.getNextFrame();
      final image = frame.image;
      final byteData =
          await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      codec.dispose();
      if (byteData == null) return null;

      final data = byteData.buffer.asUint8List();
      double domR = 0, domG = 0, domB = 0, domW = 0;
      double vibR = 0, vibG = 0, vibB = 0, vibW = 0;
      double bestScore = -1;
      Color bestVib = BurnColors.laserAmber;

      // Focus slightly more on the lower half so the fade color matches the
      // bottom edge of the artwork seamlessly.
      for (var i = 0; i + 3 < data.length; i += 4) {
        final a = data[i + 3];
        if (a < 128) continue;
        final r = data[i];
        final g = data[i + 1];
        final b = data[i + 2];
        final color = Color.fromARGB(255, r, g, b);
        final hsl = HSLColor.fromColor(color);
        final pxIndex = i ~/ 4;
        final yFrac = (pxIndex ~/ 32) / 31.0;

        // Weighted dominant average (favor bottom 60% of cover + moderate saturation)
        final lowerBoost = 0.7 + 0.9 * yFrac;
        final lumaPenalty = (hsl.lightness < 0.04 || hsl.lightness > 0.95)
            ? 0.2
            : 1.0;
        final w = lowerBoost * lumaPenalty * (0.4 + hsl.saturation);
        domR += r * w;
        domG += g * w;
        domB += b * w;
        domW += w;

        // Vibrant accent candidate (ignore dull grays / extremes)
        if (hsl.saturation > 0.22 &&
            hsl.lightness > 0.16 &&
            hsl.lightness < 0.84) {
          final midLightScore = 1.0 - (hsl.lightness - 0.52).abs() * 1.4;
          final score = hsl.saturation * math.max(0.15, midLightScore);
          if (score > bestScore) {
            bestScore = score;
            bestVib = color;
          }
          final vw = score * score;
          vibR += r * vw;
          vibG += g * vw;
          vibB += b * vw;
          vibW += vw;
        }
      }

      if (domW <= 0) return null;
      final dominant = Color.fromARGB(
        255,
        (domR / domW).round().clamp(0, 255),
        (domG / domW).round().clamp(0, 255),
        (domB / domW).round().clamp(0, 255),
      );
      final vibrant = vibW > 0
          ? Color.lerp(
              bestVib,
              Color.fromARGB(
                255,
                (vibR / vibW).round().clamp(0, 255),
                (vibG / vibW).round().clamp(0, 255),
                (vibB / vibW).round().clamp(0, 255),
              ),
              0.35,
            )!
          : dominant;

      final palette = AlbumVisualPalette.fromColors(
        dominant: dominant,
        vibrant: vibrant,
      );
      _cache[cacheKey] = palette;
      return palette;
    } catch (_) {
      return null;
    }
  }
}

/// Edge-to-edge full-bleed album artwork shared by Album Detail and Now Playing.
///
/// Renders [coverFile] filling all available space when present, or falls back
/// to a palette-matched studio gradient cover with optional optical ring accents.
class FullBleedAlbumArtwork extends StatelessWidget {
  const FullBleedAlbumArtwork({
    super.key,
    required this.albumTitle,
    required this.artistName,
    required this.coverFile,
    required this.palette,
    this.showDiscAccent = true,
  });

  final String albumTitle;
  final String artistName;
  final File? coverFile;
  final AlbumVisualPalette palette;
  final bool showDiscAccent;

  @override
  Widget build(BuildContext context) {
    final fallback = _FullBleedGenerativeCover(
      albumTitle: albumTitle,
      palette: palette,
      showDiscAccent: showDiscAccent,
    );
    final file = coverFile;
    if (file != null && file.existsSync()) {
      return Image.file(
        file,
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => fallback,
      );
    }
    return fallback;
  }
}

class _FullBleedGenerativeCover extends StatelessWidget {
  const _FullBleedGenerativeCover({
    required this.albumTitle,
    required this.palette,
    required this.showDiscAccent,
  });

  final String albumTitle;
  final AlbumVisualPalette palette;
  final bool showDiscAccent;

  String _initials(String title) {
    final words =
        title.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return 'CD';
    if (words.length == 1) {
      return words.first
          .substring(0, words.first.length.clamp(1, 2))
          .toUpperCase();
    }
    return '${words[0][0]}${words[1][0]}'.toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [palette.coverTop, palette.base, palette.coverBottom],
          stops: const [0.0, 0.55, 1.0],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (showDiscAccent) ...[
            // Large minimal optical disc silhouette bleeding off the right edge
            Positioned(
              right: -86,
              top: 44,
              child: Container(
                width: 280,
                height: 280,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: palette.accent.withValues(alpha: 0.24),
                    width: 26,
                  ),
                ),
              ),
            ),
            // Subtle inner sheen ring
            Positioned(
              right: -28,
              top: 102,
              child: Container(
                width: 164,
                height: 164,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.08),
                    width: 1.5,
                  ),
                ),
              ),
            ),
          ] else
            // Soft off-center studio light glow (no CD rings on Now Playing)
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(0.55, -0.18),
                    radius: 0.92,
                    colors: [
                      palette.accent.withValues(alpha: 0.22),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
          // Clean oversized monogram anchored high so it never collides with
          // lower hero metadata (including shorter Playlist Detail banners).
          Positioned(
            left: BurnSpace.s250,
            top: MediaQuery.paddingOf(context).top + BurnSpace.s250,
            child: Text(
              _initials(albumTitle),
              style: TextStyle(
                fontSize: 88,
                fontWeight: FontWeight.w800,
                letterSpacing: -3,
                color: Colors.white.withValues(alpha: 0.13),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
