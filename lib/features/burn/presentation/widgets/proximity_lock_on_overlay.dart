import 'package:flutter/material.dart';

import '../../../../core/theme/theme.dart';

/// NameDrop-style magnetic head-to-head proximity lock-on ripple overlay
/// emanating from the top edge of the phone (`docs/PRD.md` §4 Journey C).
class ProximityLockOnOverlay extends StatefulWidget {
  const ProximityLockOnOverlay({
    super.key,
    required this.peerName,
    required this.statusLabel,
    this.distanceMeters,
    this.triggerTier,
    this.isSending = true,
  });

  final String peerName;
  final String statusLabel;
  final double? distanceMeters;

  /// `'uwb'` or `'ble_rssi_tap'`.
  final String? triggerTier;
  final bool isSending;

  @override
  State<ProximityLockOnOverlay> createState() => _ProximityLockOnOverlayState();
}

class _ProximityLockOnOverlayState extends State<ProximityLockOnOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..repeat();
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.isSending ? BurnColors.laserAmber : BurnColors.laserCyan;
    final tierBadge = _formatTierBadge();

    return RepaintBoundary(
      child: Stack(
        key: const Key('proximity_lock_on_overlay'),
        children: [
          // Top-edge magnetic concentric ripples
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: _pulseController,
                builder: (context, _) {
                  return CustomPaint(
                    painter: _TopEdgeRipplePainter(
                      progress: _pulseController.value,
                      primaryColor: accent,
                      secondaryColor: BurnColors.laserCyan,
                    ),
                  );
                },
              ),
            ),
          ),
          // Top magnetic lock-on indicator pill
          Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: const EdgeInsets.only(top: 18, left: 20, right: 20),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(
                  color: BurnColors.cabinetElevated.withValues(alpha: 0.94),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: accent.withValues(alpha: 0.7),
                    width: 1.4,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: accent.withValues(alpha: 0.3),
                      blurRadius: 24,
                      spreadRadius: 1,
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: accent.withValues(alpha: 0.18),
                      ),
                      child: Icon(
                        Icons.sensors_rounded,
                        color: accent,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Flexible(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            tierBadge,
                            style: BurnTextStyles.rackLabel.copyWith(
                              fontSize: 10,
                              color: accent,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            widget.peerName.isNotEmpty
                                ? 'Locked onto ${widget.peerName}'
                                : 'Proximity Locked On',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: BurnColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            widget.statusLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              color: BurnColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _formatTierBadge() {
    if (widget.distanceMeters != null && widget.distanceMeters! > 0) {
      final cm = (widget.distanceMeters! * 100).round();
      return 'UWB LOCK-ON • $cm CM';
    }
    if (widget.triggerTier == 'uwb') {
      return 'UWB HEAD-TO-HEAD LOCK-ON';
    }
    if (widget.triggerTier == 'ble_rssi_tap') {
      return 'PROXIMITY LOCK-ON • BLE';
    }
    return 'MAGNETIC LOCK-ON';
  }
}

class _TopEdgeRipplePainter extends CustomPainter {
  const _TopEdgeRipplePainter({
    required this.progress,
    required this.primaryColor,
    required this.secondaryColor,
  });

  final double progress;
  final Color primaryColor;
  final Color secondaryColor;

  @override
  void paint(Canvas canvas, Size size) {
    final origin = Offset(size.width / 2, 0);
    final maxRadius = size.width * 0.95;

    // Soft top-edge magnetic aura
    final auraPaint = Paint()
      ..shader = RadialGradient(
        center: Alignment.topCenter,
        radius: 0.9,
        colors: [
          primaryColor.withValues(alpha: 0.24),
          secondaryColor.withValues(alpha: 0.08),
          Colors.transparent,
        ],
        stops: const [0.0, 0.45, 1.0],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height * 0.65));
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height * 0.65), auraPaint);

    // 3 staggered expanding ripple arcs from top edge
    for (var i = 0; i < 3; i++) {
      final phase = (progress + i / 3) % 1.0;
      final radius = 24 + phase * maxRadius;
      final alpha = (1.0 - phase) * 0.65;
      final color = i.isEven ? primaryColor : secondaryColor;
      final strokePaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6 * (1.0 - phase * 0.5)
        ..color = color.withValues(alpha: alpha);
      canvas.drawCircle(origin, radius, strokePaint);
    }
  }

  @override
  bool shouldRepaint(_TopEdgeRipplePainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.primaryColor != primaryColor ||
      oldDelegate.secondaryColor != secondaryColor;
}
