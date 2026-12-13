import 'package:burn_transport/burn_transport.dart';
import 'package:flutter/material.dart';

import '../../../../core/theme/theme.dart';

/// Always-accessible **Nearby Radar** peer cards showing BLE, Same-Wi-Fi mDNS,
/// Nearby Connections, and Multipeer peers for 1-tap burning without waiting
/// for UWB head-to-head lock-on (`docs/PRD.md` §5, `docs/WORK_ORDERS.md` WO-4).
class NearbyRadarPanel extends StatelessWidget {
  const NearbyRadarPanel({
    super.key,
    required this.peers,
    required this.isSending,
    required this.onSelectPeer,
    this.isScanning = true,
  });

  final List<DiscoveredPeer> peers;
  final bool isSending;
  final ValueChanged<DiscoveredPeer> onSelectPeer;
  final bool isScanning;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('nearby_radar_panel'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: BurnColors.cabinetSurface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: BurnColors.cabinetBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              _RadarBeaconDot(active: isScanning),
              const SizedBox(width: 8),
              const Text(
                'NEARBY RADAR',
                style: BurnTextStyles.rackLabel,
              ),
              const Spacer(),
              Text(
                peers.isEmpty
                    ? (isScanning ? 'Scanning…' : 'Idle')
                    : '${peers.length} ${peers.length == 1 ? 'device' : 'devices'}',
                style: BurnTextStyles.deckReadoutMuted.copyWith(fontSize: 11.5),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (peers.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                isSending
                    ? 'Ask your friend to open BurnDrop (or tap Receive CD). Nearby phones on BLE or the same Wi-Fi will appear here automatically.'
                    : 'Waiting for a friend to tap "Burn Copy" nearby or on the same Wi-Fi network…',
                style: const TextStyle(
                  fontSize: 12.5,
                  height: 1.4,
                  color: BurnColors.textSecondary,
                ),
              ),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: peers.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (_, index) {
                final peer = peers[index];
                return _NearbyPeerCard(
                  peer: peer,
                  isSending: isSending,
                  onTap: () {
                    BurnHaptics.tap();
                    onSelectPeer(peer);
                  },
                );
              },
            ),
        ],
      ),
    );
  }
}

class _NearbyPeerCard extends StatelessWidget {
  const _NearbyPeerCard({
    required this.peer,
    required this.isSending,
    required this.onTap,
  });

  final DiscoveredPeer peer;
  final bool isSending;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = isSending ? BurnColors.laserAmber : BurnColors.laserCyan;
    final transportLabel = _transportText(peer.transportHint);
    final distanceLabel = _proximityText(peer);

    return Material(
      color: BurnColors.cabinetElevated,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: Key('radar_peer_${peer.peerId}'),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: BurnColors.cabinetBorder),
          ),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  peer.os == TransportOs.ios
                      ? Icons.phone_iphone_rounded
                      : Icons.phone_android_rounded,
                  color: accent,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      peer.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      distanceLabel != null
                          ? '$transportLabel • $distanceLabel'
                          : transportLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: BurnColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: accent,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  isSending ? 'Burn' : 'Connect',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                    color: Color(0xFF140A02),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _transportText(TransportHint hint) {
    return switch (hint) {
      TransportHint.mdns => 'Same Wi-Fi',
      TransportHint.ble => 'Nearby BLE',
      TransportHint.multipeer => 'Apple AWDL',
      TransportHint.nearby => 'Android Nearby',
      TransportHint.wifiDirect => 'Wi-Fi Direct',
      TransportHint.wifiAware => 'Wi-Fi Aware',
      TransportHint.hotspot => 'Direct Hotspot',
    };
  }

  String? _proximityText(DiscoveredPeer peer) {
    if (peer.distanceMeters != null && peer.distanceMeters! > 0) {
      if (peer.distanceMeters! < 1.0) {
        return '${(peer.distanceMeters! * 100).round()} cm';
      }
      return '${peer.distanceMeters!.toStringAsFixed(1)} m';
    }
    if (peer.rssi != null) {
      return '${peer.rssi} dBm';
    }
    if (peer.lanHost != null && peer.lanHost!.isNotEmpty) {
      return peer.lanHost;
    }
    return null;
  }
}

class _RadarBeaconDot extends StatefulWidget {
  const _RadarBeaconDot({required this.active});

  final bool active;

  @override
  State<_RadarBeaconDot> createState() => _RadarBeaconDotState();
}

class _RadarBeaconDotState extends State<_RadarBeaconDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
    if (widget.active) _controller.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(covariant _RadarBeaconDot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !_controller.isAnimating) {
      _controller.repeat(reverse: true);
    } else if (!widget.active && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (_, _) {
        final alpha = widget.active ? (0.4 + _controller.value * 0.6) : 0.3;
        return Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: BurnColors.laserCyan.withValues(alpha: alpha),
            boxShadow: widget.active
                ? [
                    BoxShadow(
                      color: BurnColors.laserCyan.withValues(alpha: alpha * 0.7),
                      blurRadius: 8,
                    ),
                  ]
                : null,
          ),
        );
      },
    );
  }
}
