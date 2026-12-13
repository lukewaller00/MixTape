import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../../core/theme/theme.dart';
import '../../domain/transfer_models.dart';

/// Receiver's incoming album preview card showing cover art, metadata,
/// sender provenance, iOS OGG/Opus codec warning banner, and Accept / Decline
/// CTAs (`docs/PRD.md` §4 Journey C, `docs/WORK_ORDERS.md` WO-4).
class IncomingOfferCard extends StatelessWidget {
  const IncomingOfferCard({
    super.key,
    required this.manifest,
    required this.senderName,
    required this.onAccept,
    required this.onDecline,
    this.coverBytes,
    this.sasCode,
    this.showIosCodecWarning = false,
  });

  final AlbumOfferManifest manifest;
  final String senderName;
  final VoidCallback onAccept;
  final VoidCallback onDecline;
  final Uint8List? coverBytes;
  final String? sasCode;

  /// True when receiving OGG/Opus tracks (always warns clearly on iOS or when
  /// explicitly flagged so users know before accepting).
  final bool showIosCodecWarning;

  @override
  Widget build(BuildContext context) {
    final warnCodec = showIosCodecWarning || manifest.hasIosUnsupportedCodecsInAlbum;

    return Container(
      key: const Key('incoming_offer_card'),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: BurnColors.cabinetSurface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: BurnColors.laserCyan.withValues(alpha: 0.55),
          width: 1.4,
        ),
        boxShadow: [
          BoxShadow(
            color: BurnColors.laserCyan.withValues(alpha: 0.14),
            blurRadius: 24,
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'INCOMING CD-R FROM ${senderName.toUpperCase()}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: BurnTextStyles.rackLabel.copyWith(
              color: BurnColors.laserCyan,
            ),
          ),
          const SizedBox(height: 14),
          JewelCaseArt(
            albumTitle: manifest.albumTitle,
            artistName: manifest.artistName,
            coverBytes: coverBytes,
            isBurnedCd: true,
            size: 148,
          ),
          const SizedBox(height: 14),
          Text(
            manifest.albumTitle,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w900,
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            manifest.artistName,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: BurnColors.textSecondary,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            [
              if (manifest.releaseYear != null) '${manifest.releaseYear}',
              '${manifest.trackCount} ${manifest.trackCount == 1 ? 'track' : 'tracks'}',
              formatBytes(manifest.totalBytes),
            ].join(' • '),
            style: BurnTextStyles.deckReadoutMuted,
          ),
          if (sasCode != null && sasCode!.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: BurnColors.cabinetElevated,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: BurnColors.cabinetBorder),
              ),
              child: Text(
                'SAS CODE: ${formatSasCode(sasCode!)}',
                style: BurnTextStyles.deckReadout.copyWith(
                  color: BurnColors.laserCyan,
                  letterSpacing: 1.5,
                ),
              ),
            ),
          ],
          if (warnCodec) ...[
            const SizedBox(height: 12),
            Container(
              key: const Key('ios_codec_warning_banner'),
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(
                color: BurnColors.statusWarning.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: BurnColors.statusWarning.withValues(alpha: 0.45),
                ),
              ),
              child: const Row(
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    color: BurnColors.statusWarning,
                    size: 20,
                  ),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Contains OGG/Opus audio: plays natively on Android, but iOS AVPlayer does not support OGG/Opus in v1.',
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.35,
                        color: BurnColors.statusWarning,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  key: const Key('incoming_offer_decline_btn'),
                  onPressed: () {
                    BurnHaptics.tap();
                    onDecline();
                  },
                  child: const Text('Decline'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: FilledButton.icon(
                  key: const Key('incoming_offer_accept_btn'),
                  onPressed: () {
                    BurnHaptics.lockOnPulse();
                    onAccept();
                  },
                  icon: const Icon(Icons.album_rounded, size: 19),
                  label: const Text('Accept Burn'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Tactile banner shown whenever a burn was interrupted and preserved in
/// `PausedResumable` state (`docs/PRD.md` §4 Journey C).
class PausedResumeBanner extends StatelessWidget {
  const PausedResumeBanner({
    super.key,
    required this.albumTitle,
    required this.progressFraction,
    required this.resumeFileIndex,
    required this.onResume,
    required this.onDiscard,
    this.peerName,
    this.trackCount,
  });

  final String albumTitle;
  final double progressFraction;
  final int resumeFileIndex;
  final VoidCallback onResume;
  final VoidCallback onDiscard;
  final String? peerName;
  final int? trackCount;

  @override
  Widget build(BuildContext context) {
    final pct = (progressFraction.clamp(0.0, 1.0) * 100).round();
    final trackLabel = trackCount != null && trackCount! > 0
        ? 'Track ${(resumeFileIndex + 1).clamp(1, trackCount!)} of $trackCount • $pct% verified'
        : '$pct% verified on disk';

    return Container(
      key: const Key('paused_resume_banner'),
      margin: const EdgeInsets.fromLTRB(14, 10, 14, 6),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: BurnColors.statusWarning.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: BurnColors.statusWarning.withValues(alpha: 0.5),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(
                Icons.pause_circle_filled_rounded,
                color: BurnColors.statusWarning,
                size: 20,
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'BURN PAUSED • RESUMABLE',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.2,
                    color: BurnColors.statusWarning,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '$pct%',
                style: BurnTextStyles.deckReadout.copyWith(
                  color: BurnColors.statusWarning,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            albumTitle,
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
            peerName != null && peerName!.isNotEmpty
                ? '$trackLabel • Peer: $peerName'
                : trackLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 12,
              color: BurnColors.textSecondary,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  key: const Key('paused_resume_btn'),
                  style: FilledButton.styleFrom(
                    backgroundColor: BurnColors.statusWarning,
                    foregroundColor: const Color(0xFF1E1300),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                  ),
                  onPressed: () {
                    BurnHaptics.tap();
                    onResume();
                  },
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: const Text('Resume Burn'),
                ),
              ),
              const SizedBox(width: 10),
              OutlinedButton(
                key: const Key('paused_discard_btn'),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                ),
                onPressed: () {
                  BurnHaptics.tap();
                  onDiscard();
                },
                child: const Text('Discard'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Non-blocking permission rationale card explaining local-only Bluetooth,
/// Nearby Wi-Fi, UWB, and Notification usage (`docs/PRD.md` §5 & §6).
class PermissionRationaleCard extends StatelessWidget {
  const PermissionRationaleCard({
    super.key,
    required this.onRequestPermissions,
    this.permanentlyDenied = false,
    this.rationaleDetail,
  });

  final VoidCallback onRequestPermissions;
  final bool permanentlyDenied;
  final String? rationaleDetail;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('permission_rationale_card'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: BurnColors.cabinetSurface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: BurnColors.laserCyan.withValues(alpha: 0.4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          const Row(
            children: [
              Icon(
                Icons.bluetooth_searching_rounded,
                color: BurnColors.laserCyan,
                size: 20,
              ),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Enable Proximity Radios',
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            rationaleDetail ??
                'Bluetooth, Nearby Wi-Fi, and UWB are used strictly while burning an album phone-to-phone. Zero location history or telemetry is ever collected. Same-Wi-Fi Radar and QR Burn Codes remain available even without Bluetooth.',
            style: const TextStyle(
              fontSize: 12,
              height: 1.4,
              color: BurnColors.textSecondary,
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              key: const Key('permission_grant_btn'),
              style: OutlinedButton.styleFrom(
                foregroundColor: BurnColors.laserCyan,
                side: BorderSide(
                  color: BurnColors.laserCyan.withValues(alpha: 0.5),
                ),
              ),
              onPressed: () {
                BurnHaptics.tap();
                onRequestPermissions();
              },
              icon: Icon(
                permanentlyDenied
                    ? Icons.settings_outlined
                    : Icons.check_circle_outline_rounded,
                size: 18,
              ),
              label: Text(
                permanentlyDenied
                    ? 'Permissions Disabled — Retry or Use QR'
                    : 'Allow Bluetooth & Nearby Wi-Fi',
              ),
            ),
          ),
        ],
      ),
    );
  }
}
