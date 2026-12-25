import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'album_palette.dart';
import 'burn_theme.dart';
import 'formatters.dart';

/// Tactile smoked-acrylic CD Jewel Case frame with authentic left spine ridges,
/// specular plastic sheen, and optional metallic CD-R styling for friend-burned
/// copies (`docs/PRD.md` §5).
class JewelCaseArt extends StatelessWidget {
  const JewelCaseArt({
    super.key,
    required this.albumTitle,
    required this.artistName,
    this.coverFile,
    this.coverBytes,
    this.isBurnedCd = false,
    this.size,
    this.showCdrBadge = true,
    this.borderRadius = 10.0,
  });

  final String albumTitle;
  final String artistName;
  final File? coverFile;
  final Uint8List? coverBytes;
  final bool isBurnedCd;
  final double? size;
  final bool showCdrBadge;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final caseWidget = AspectRatio(
      aspectRatio: 1.0, // Minimal studio square cover with subtle CD spine accent
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final spineWidth = width < 80 ? 3.0 : 4.5;
          return Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(borderRadius),
              color: BurnColors.cabinetElevated,
              border: Border.all(
                color: isBurnedCd
                    ? BurnColors.laserCyan.withValues(alpha: 0.38)
                    : BurnColors.cabinetBorder,
                width: 1.0,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.36),
                  blurRadius: 12,
                  offset: const Offset(0, 5),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(borderRadius - 1),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _CoverImageSurface(
                    albumTitle: albumTitle,
                    artistName: artistName,
                    coverFile: coverFile,
                    coverBytes: coverBytes,
                    isBurnedCd: isBurnedCd,
                  ),
                  // Subtle translucent left acrylic spine highlight (restrained CD nod)
                  Positioned(
                    top: 0,
                    bottom: 0,
                    left: 0,
                    width: spineWidth,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: isBurnedCd
                              ? BurnColors.laserCyan.withValues(alpha: 0.18)
                              : Colors.white.withValues(alpha: 0.12),
                          border: Border(
                            right: BorderSide(
                              color: Colors.black.withValues(alpha: 0.25),
                              width: 0.6,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  // Quiet diagonal acrylic glass sheen
                  const IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            Color(0x14FFFFFF),
                            Color(0x00FFFFFF),
                            Color(0x08FFFFFF),
                          ],
                          stops: [0.0, 0.45, 1.0],
                        ),
                      ),
                    ),
                  ),
                  // Top-right minimal CD-R pill badge on friend-burned copies
                  if (isBurnedCd && showCdrBadge)
                    Positioned(
                      top: 7,
                      right: 7,
                      child: _CdrChip(compact: width < 140),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );

    if (size != null) {
      return SizedBox(width: size, child: caseWidget);
    }
    return caseWidget;
  }
}

class _CoverImageSurface extends StatelessWidget {
  const _CoverImageSurface({
    required this.albumTitle,
    required this.artistName,
    required this.coverFile,
    required this.coverBytes,
    required this.isBurnedCd,
  });

  final String albumTitle;
  final String artistName;
  final File? coverFile;
  final Uint8List? coverBytes;
  final bool isBurnedCd;

  @override
  Widget build(BuildContext context) {
    final fallback = _GenerativeCoverArt(
      albumTitle: albumTitle,
      artistName: artistName,
      isBurnedCd: isBurnedCd,
    );

    if (coverBytes != null && coverBytes!.isNotEmpty) {
      return Image.memory(
        coverBytes!,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => fallback,
      );
    }

    final file = coverFile;
    if (file != null && file.existsSync()) {
      return Image.file(
        file,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => fallback,
      );
    }

    return fallback;
  }
}

class _GenerativeCoverArt extends StatelessWidget {
  const _GenerativeCoverArt({
    required this.albumTitle,
    required this.artistName,
    required this.isBurnedCd,
  });

  final String albumTitle;
  final String artistName;
  final bool isBurnedCd;

  @override
  Widget build(BuildContext context) {
    final palette = generativeCoverPaletteFor(albumTitle, artistName);
    final initials = _initialsFor(albumTitle);

    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [palette[0], palette[2]],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Subtle thin disc-arc studio watermark
          Positioned(
            right: -22,
            bottom: -22,
            child: Container(
              width: 96,
              height: 96,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: palette[1].withValues(alpha: 0.36),
                  width: 8,
                ),
              ),
            ),
          ),
          Center(
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  initials,
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.6,
                    color: Colors.white.withValues(alpha: 0.92),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _initialsFor(String title) {
    final words = title.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return 'CD';
    if (words.length == 1) {
      return words.first.substring(0, words.first.length.clamp(1, 2)).toUpperCase();
    }
    return '${words[0][0]}${words[1][0]}'.toUpperCase();
  }
}

class _CdrChip extends StatelessWidget {
  const _CdrChip({required this.compact});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 6 : 8,
        vertical: compact ? 2.5 : 3.5,
      ),
      decoration: BoxDecoration(
        color: BurnColors.cabinetBg.withValues(alpha: 0.78),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(
          color: BurnColors.laserCyan.withValues(alpha: 0.5),
          width: 0.9,
        ),
      ),
      child: Text(
        'CD-R',
        style: TextStyle(
          fontSize: compact ? 8.5 : 9.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.8,
          color: BurnColors.laserCyan,
        ),
      ),
    );
  }
}

/// Tactile metallic CD-R provenance badge displaying
/// `"Burned from <Name> • <Date>"` (`docs/PRD.md` §3 & §4).
class CdrProvenanceBadge extends StatelessWidget {
  const CdrProvenanceBadge({
    super.key,
    required this.burnedFromName,
    required this.burnedAt,
    this.compact = false,
  });

  final String? burnedFromName;
  final DateTime? burnedAt;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final text = formatBurnProvenance(
      burnedFromName: burnedFromName,
      burnedAt: burnedAt,
    );

    if (compact) {
      return Row(
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: BurnGradients.cdrBadgePill,
            ),
          ),
          const SizedBox(width: 5),
          Expanded(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: BurnColors.laserCyan,
              ),
            ),
          ),
        ],
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        gradient: BurnGradients.cdrMetallicSheen,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(
          color: BurnColors.laserCyan.withValues(alpha: 0.35),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
            decoration: BoxDecoration(
              gradient: BurnGradients.cdrBadgePill,
              borderRadius: BorderRadius.circular(4),
            ),
            child: const Text(
              'CD-R',
              style: TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w900,
                letterSpacing: 0.6,
                color: Color(0xFF10131A),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: BurnColors.cdSilverLight,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
