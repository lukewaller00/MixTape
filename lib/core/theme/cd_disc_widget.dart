import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'burn_theme.dart';

/// Authentic optical CD / metallic CD-R disc widget with smooth playback spin,
/// polycarbonate spindle hub, iridescent refraction bands, and optional radial
/// inner-hub-to-outer-rim laser burn progress (`docs/PRD.md` §5).
class SpinningCdDisc extends StatefulWidget {
  const SpinningCdDisc({
    super.key,
    required this.size,
    this.isSpinning = false,
    this.spinDuration = const Duration(seconds: 10),
    this.coverFile,
    this.coverBytes,
    this.isBlankCdr = false,
    this.burnProgress,
    this.isLaserActive = false,
    this.accentColor = BurnColors.laserAmber,
    this.discLabel,
  });

  final double size;
  final bool isSpinning;
  final Duration spinDuration;
  final File? coverFile;
  final Uint8List? coverBytes;

  /// When true, renders the bare iridescent metallic CD-R surface (ideal for
  /// Blank CD receive mode and laser burning).
  final bool isBlankCdr;

  /// Optional `0.0..1.0` burn fill expanding radially from the inner hub to the
  /// outer rim.
  final double? burnProgress;

  /// When true, draws an active glowing optical write-head laser dot on the
  /// active burn track radius.
  final bool isLaserActive;
  final Color accentColor;
  final String? discLabel;

  @override
  State<SpinningCdDisc> createState() => _SpinningCdDiscState();
}

class _SpinningCdDiscState extends State<SpinningCdDisc>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.spinDuration,
    );
    if (widget.isSpinning) {
      _controller.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant SpinningCdDisc oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.spinDuration != widget.spinDuration) {
      _controller.duration = widget.spinDuration;
      if (widget.isSpinning) {
        _controller.repeat();
      }
    }
    if (widget.isSpinning && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!widget.isSpinning && _controller.isAnimating) {
      _controller.stop(canceled: false);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasArtwork = !widget.isBlankCdr &&
        ((widget.coverBytes != null && widget.coverBytes!.isNotEmpty) ||
            (widget.coverFile != null && widget.coverFile!.existsSync()));

    return RepaintBoundary(
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: Stack(
          alignment: Alignment.center,
          children: [
            // Soft outer optical halo
            if (widget.isLaserActive || widget.burnProgress != null)
              Container(
                width: widget.size,
                height: widget.size,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: widget.accentColor.withValues(alpha: 0.22),
                      blurRadius: 34,
                      spreadRadius: 2,
                    ),
                  ],
                ),
              ),
            // Rotating optical platter & printed artwork
            AnimatedBuilder(
              animation: _controller,
              builder: (context, child) {
                return Transform.rotate(
                  angle: _controller.value * 2 * math.pi,
                  child: child,
                );
              },
              child: ClipOval(
                child: SizedBox(
                  width: widget.size,
                  height: widget.size,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (hasArtwork) _buildArtworkLayer(),
                      CustomPaint(
                        painter: CdDiscSurfacePainter(
                          hasArtwork: hasArtwork,
                          isBlankCdr: widget.isBlankCdr,
                          burnProgress: widget.burnProgress,
                          accentColor: widget.accentColor,
                        ),
                      ),
                      if (widget.discLabel != null && !hasArtwork)
                        Align(
                          alignment: const Alignment(0, -0.52),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 24),
                            child: Text(
                              widget.discLabel!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: (widget.size * 0.052).clamp(9.0, 14.0),
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.4,
                                color: const Color(0xFF141821).withValues(alpha: 0.72),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            // Stationary laser write-head overlay (reads/burns at current radial track)
            if (widget.burnProgress != null)
              IgnorePointer(
                child: CustomPaint(
                  size: Size.square(widget.size),
                  painter: _LaserHeadOverlayPainter(
                    burnProgress: widget.burnProgress!.clamp(0.0, 1.0),
                    isLaserActive: widget.isLaserActive,
                    accentColor: widget.accentColor,
                  ),
                ),
              ),
            // Stationary center polycarbonate spindle cutout
            IgnorePointer(
              child: CustomPaint(
                size: Size.square(widget.size),
                painter: _SpindleHubPainter(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildArtworkLayer() {
    if (widget.coverBytes != null && widget.coverBytes!.isNotEmpty) {
      return Image.memory(
        widget.coverBytes!,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      );
    }
    if (widget.coverFile != null && widget.coverFile!.existsSync()) {
      return Image.file(
        widget.coverFile!,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      );
    }
    return const SizedBox.shrink();
  }
}

/// Paints the metallic polycarbonate platter, fine concentric track grooves,
/// iridescent CD-R reflection wedges, and radial burned data area.
class CdDiscSurfacePainter extends CustomPainter {
  const CdDiscSurfacePainter({
    required this.hasArtwork,
    required this.isBlankCdr,
    required this.burnProgress,
    required this.accentColor,
  });

  final bool hasArtwork;
  final bool isBlankCdr;
  final double? burnProgress;
  final Color accentColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.shortestSide / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);

    if (!hasArtwork) {
      // Base metallic silver/cyan polycarbonate CD-R gradient
      final basePaint = Paint()
        ..shader = const SweepGradient(
          colors: [
            Color(0xFFD5DCE6),
            Color(0xFF9EA8B8),
            Color(0xFF7BE8DF),
            Color(0xFFC0AEFF),
            Color(0xFFE9D2E6),
            Color(0xFFA7B2C2),
            Color(0xFF6E7788),
            Color(0xFFD5DCE6),
          ],
          stops: [0.0, 0.14, 0.28, 0.42, 0.56, 0.72, 0.86, 1.0],
        ).createShader(rect);
      canvas.drawCircle(center, radius, basePaint);

      // Opposite anisotropic prism reflection
      final prismOverlay = Paint()
        ..shader = SweepGradient(
          startAngle: math.pi * 0.4,
          colors: [
            Colors.white.withValues(alpha: 0.22),
            BurnColors.cdPrismCyan.withValues(alpha: 0.18),
            Colors.transparent,
            BurnColors.cdPrismPink.withValues(alpha: 0.20),
            Colors.white.withValues(alpha: 0.26),
            Colors.transparent,
            Colors.white.withValues(alpha: 0.22),
          ],
        ).createShader(rect);
      canvas.drawCircle(center, radius, prismOverlay);
    } else {
      // Subtle translucent metallic edge sheen over printed CD artwork
      final printedSheen = Paint()
        ..shader = SweepGradient(
          colors: [
            Colors.white.withValues(alpha: 0.14),
            Colors.transparent,
            Colors.black.withValues(alpha: 0.18),
            Colors.transparent,
            Colors.white.withValues(alpha: 0.12),
            Colors.transparent,
            Colors.white.withValues(alpha: 0.14),
          ],
        ).createShader(rect);
      canvas.drawCircle(center, radius, printedSheen);
    }

    // Concentric optical grooves
    final innerDataR = radius * 0.34;
    final outerDataR = radius * 0.94;
    final groovePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.6
      ..color = (hasArtwork ? Colors.white : Colors.black)
          .withValues(alpha: hasArtwork ? 0.08 : 0.12);

    const grooveCount = 14;
    for (var i = 0; i <= grooveCount; i++) {
      final r = innerDataR + (outerDataR - innerDataR) * (i / grooveCount);
      canvas.drawCircle(center, r, groovePaint);
    }

    // Radial CD-R burned region (inner hub -> outer rim)
    if (burnProgress != null && burnProgress! > 0) {
      final p = burnProgress!.clamp(0.0, 1.0);
      final burnedOuterR = innerDataR + (outerDataR - innerDataR) * p;
      final bandWidth = burnedOuterR - innerDataR;
      final midR = innerDataR + bandWidth / 2;

      final burnedBandPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = bandWidth
        ..shader = SweepGradient(
          colors: [
            accentColor.withValues(alpha: 0.42),
            BurnColors.laserAmberBright.withValues(alpha: 0.36),
            BurnColors.cdPrismCyan.withValues(alpha: 0.38),
            BurnColors.cdPrismViolet.withValues(alpha: 0.36),
            accentColor.withValues(alpha: 0.42),
          ],
        ).createShader(rect);
      canvas.drawCircle(center, midR, burnedBandPaint);

      // Crisp etched ring at the active burn frontier
      final frontierPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..color = accentColor.withValues(alpha: 0.95);
      canvas.drawCircle(center, burnedOuterR, frontierPaint);
    }

    // Outer polycarbonate rim bevel
    final outerRim = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..color = Colors.white.withValues(alpha: 0.38);
    canvas.drawCircle(center, radius - 1.0, outerRim);
  }

  @override
  bool shouldRepaint(CdDiscSurfacePainter oldDelegate) =>
      oldDelegate.hasArtwork != hasArtwork ||
      oldDelegate.isBlankCdr != isBlankCdr ||
      oldDelegate.burnProgress != burnProgress ||
      oldDelegate.accentColor != accentColor;
}

class _LaserHeadOverlayPainter extends CustomPainter {
  const _LaserHeadOverlayPainter({
    required this.burnProgress,
    required this.isLaserActive,
    required this.accentColor,
  });

  final double burnProgress;
  final bool isLaserActive;
  final Color accentColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.shortestSide / 2;
    final innerDataR = radius * 0.34;
    final outerDataR = radius * 0.94;

    // Outer progress ring arc right around the rim
    final ringRect = Rect.fromCircle(center: center, radius: radius - 2.5);
    final bgRing = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.5
      ..color = BurnColors.cabinetBorder.withValues(alpha: 0.7);
    canvas.drawCircle(center, radius - 2.5, bgRing);

    if (burnProgress > 0) {
      final fgRing = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 4.0
        ..color = accentColor;
      canvas.drawArc(
        ringRect,
        -math.pi / 2,
        2 * math.pi * burnProgress,
        false,
        fgRing,
      );
    }

    // Active optical laser dot riding from inner hub toward outer rim
    if (isLaserActive) {
      final activeR = innerDataR + (outerDataR - innerDataR) * burnProgress;
      const laserAngle = -math.pi / 4;
      final dotPos = Offset(
        center.dx + activeR * math.cos(laserAngle),
        center.dy + activeR * math.sin(laserAngle),
      );
      final glowPaint = Paint()
        ..color = accentColor.withValues(alpha: 0.55)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8);
      canvas.drawCircle(dotPos, 7, glowPaint);

      final corePaint = Paint()..color = Colors.white;
      canvas.drawCircle(dotPos, 2.8, corePaint);
    }
  }

  @override
  bool shouldRepaint(_LaserHeadOverlayPainter oldDelegate) =>
      oldDelegate.burnProgress != burnProgress ||
      oldDelegate.isLaserActive != isLaserActive ||
      oldDelegate.accentColor != accentColor;
}

class _SpindleHubPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.shortestSide / 2;

    // Clear polycarbonate clamping ring
    final clampR = radius * 0.28;
    final clampPaint = Paint()
      ..color = const Color(0xFF14161D).withValues(alpha: 0.65);
    canvas.drawCircle(center, clampR, clampPaint);

    final clampBorder = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = Colors.white.withValues(alpha: 0.35);
    canvas.drawCircle(center, clampR, clampBorder);

    // Inner stacking ring ridge
    final stackBorder = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..color = Colors.white.withValues(alpha: 0.2);
    canvas.drawCircle(center, radius * 0.21, stackBorder);

    // Center spindle hole
    final holeR = radius * 0.125;
    final holePaint = Paint()..color = BurnColors.cabinetBg;
    canvas.drawCircle(center, holeR, holePaint);

    final holeRim = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = BurnColors.cabinetBorder;
    canvas.drawCircle(center, holeR, holeRim);
  }

  @override
  bool shouldRepaint(covariant _SpindleHubPainter oldDelegate) => false;
}
