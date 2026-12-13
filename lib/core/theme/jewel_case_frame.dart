import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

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
    this.borderRadius = 8.0,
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
      aspectRatio: 1.07, // Classic CD jewel case proportion (width slightly > height)
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final spineWidth = (width * 0.088).clamp(8.0, 22.0);
          return Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(borderRadius),
              gradient: isBurnedCd ? BurnGradients.cdrMetallicSheen : null,
              color: isBurnedCd ? null : BurnColors.cabinetElevated,
              border: Border.all(
                color: isBurnedCd
                    ? BurnColors.laserCyan.withValues(alpha: 0.45)
                    : BurnColors.jewelRim,
                width: isBurnedCd ? 1.4 : 1.0,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.55),
                  blurRadius: 14,
                  offset: const Offset(0, 7),
                ),
                if (isBurnedCd)
                  BoxShadow(
                    color: BurnColors.laserCyan.withValues(alpha: 0.14),
                    blurRadius: 16,
                    spreadRadius: -2,
                  ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(borderRadius - 1),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Row(
                    children: [
                      // Left plastic jewel-case spine with classic horizontal tray ridges
                      _JewelCaseSpine(
                        width: spineWidth,
                        isBurnedCd: isBurnedCd,
                      ),
                      // Cover art bay
                      Expanded(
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
                            // Subtle diagonal acrylic specular gloss
                            const IgnorePointer(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: BurnGradients.jewelGloss,
                                ),
                              ),
                            ),
                            // Inner acrylic bezel highlight on top & right edges
                            IgnorePointer(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  border: Border(
                                    top: BorderSide(
                                      color: BurnColors.jewelHighlight
                                          .withValues(alpha: 0.4),
                                      width: 1,
                                    ),
                                    left: BorderSide(
                                      color: Colors.black.withValues(alpha: 0.45),
                                      width: 1,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  // Top-right metallic CD-R badge on friend-burned copies
                  if (isBurnedCd && showCdrBadge)
                    Positioned(
                      top: 6,
                      right: 6,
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

class _JewelCaseSpine extends StatelessWidget {
  const _JewelCaseSpine({
    required this.width,
    required this.isBurnedCd,
  });

  final double width;
  final bool isBurnedCd;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      decoration: BoxDecoration(
        color: isBurnedCd ? const Color(0xFF161D24) : BurnColors.jewelHingeBg,
        border: Border(
          right: BorderSide(
            color: isBurnedCd
                ? BurnColors.cdPrismCyan.withValues(alpha: 0.35)
                : Colors.white.withValues(alpha: 0.14),
            width: 1,
          ),
        ),
      ),
      child: CustomPaint(
        painter: _SpineRidgePainter(isBurnedCd: isBurnedCd),
      ),
    );
  }
}

class _SpineRidgePainter extends CustomPainter {
  const _SpineRidgePainter({required this.isBurnedCd});

  final bool isBurnedCd;

  @override
  void paint(Canvas canvas, Size size) {
    final ridgePaint = Paint()
      ..color = isBurnedCd
          ? BurnColors.cdSilverLight.withValues(alpha: 0.16)
          : Colors.white.withValues(alpha: 0.09)
      ..strokeWidth = 1.0;

    final shadowPaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.5)
      ..strokeWidth = 1.0;

    // Horizontal clear-plastic grip ridges along the left tray spine
    const spacing = 4.0;
    for (double y = 5; y < size.height - 4; y += spacing) {
      canvas.drawLine(Offset(2, y), Offset(size.width - 2, y), ridgePaint);
      canvas.drawLine(
        Offset(2, y + 1),
        Offset(size.width - 2, y + 1),
        shadowPaint,
      );
    }

    // Subtle vertical specular highlight down the hinge crease
    final verticalGloss = Paint()
      ..shader = LinearGradient(
        colors: [
          Colors.white.withValues(alpha: 0.16),
          Colors.transparent,
        ],
      ).createShader(Rect.fromLTWH(0, 0, size.width * 0.45, size.height));
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width * 0.45, size.height),
      verticalGloss,
    );
  }

  @override
  bool shouldRepaint(_SpineRidgePainter oldDelegate) =>
      oldDelegate.isBurnedCd != isBurnedCd;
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

  static const List<List<Color>> _palettes = [
    [Color(0xFF1F2B44), Color(0xFFDF6832), Color(0xFF0E1422)],
    [Color(0xFF1B3A3B), Color(0xFF39D2C0), Color(0xFF0E1B1F)],
    [Color(0xFF33203E), Color(0xFFE65B9E), Color(0xFF160E1F)],
    [Color(0xFF382A1E), Color(0xFFF0B449), Color(0xFF1A120C)],
    [Color(0xFF202542), Color(0xFF7B74FF), Color(0xFF0E1021)],
    [Color(0xFF2C1E26), Color(0xFFFF6B4A), Color(0xFF140D11)],
  ];

  @override
  Widget build(BuildContext context) {
    final seed = (albumTitle.hashCode ^ artistName.hashCode).abs();
    final palette = _palettes[seed % _palettes.length];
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
          // Subtle physical CD silhouette watermark
          Positioned(
            right: -18,
            bottom: -18,
            child: Container(
              width: 90,
              height: 90,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: palette[1].withValues(alpha: 0.35),
                  width: 10,
                ),
              ),
            ),
          ),
          // Accent stripe like classic cassette / CD liner cards
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 6,
            child: ColoredBox(color: palette[1].withValues(alpha: 0.85)),
          ),
          Center(
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      initials,
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1.5,
                        color: Colors.white.withValues(alpha: 0.9),
                      ),
                    ),
                    if (isBurnedCd) ...[
                      const SizedBox(height: 2),
                      Text(
                        '700MB • 80MIN',
                        style: TextStyle(
                          fontSize: 8,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.1,
                          color: BurnColors.cdPrismCyan.withValues(alpha: 0.8),
                        ),
                      ),
                    ],
                  ],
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
        horizontal: compact ? 5 : 7,
        vertical: compact ? 2 : 3,
      ),
      decoration: BoxDecoration(
        gradient: BurnGradients.cdrBadgePill,
        borderRadius: BorderRadius.circular(5),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.5),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.album_rounded,
            size: compact ? 9 : 11,
            color: const Color(0xFF10131A),
          ),
          const SizedBox(width: 3),
          Text(
            'CD-R',
            style: TextStyle(
              fontSize: compact ? 8.5 : 10,
              fontWeight: FontWeight.w900,
              letterSpacing: 0.7,
              color: const Color(0xFF10131A),
            ),
          ),
        ],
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
