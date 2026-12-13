import 'package:flutter/material.dart';

import '../../../../core/theme/theme.dart';
import '../../domain/transfer_models.dart';
import '../../domain/transfer_state.dart';

/// Synchronized circular CD-R laser-burn progress display showing radial hub-to-rim
/// burning, live track progress, MB/s throughput, ETA, and optional 6-digit SAS
/// verification badge (`docs/PRD.md` §4 & §5, `docs/WORK_ORDERS.md` WO-4).
class BurnLaserProgressStage extends StatelessWidget {
  const BurnLaserProgressStage({
    super.key,
    required this.phase,
    required this.progress,
    required this.albumTitle,
    required this.artistName,
    required this.isSending,
    this.peerName,
    this.currentTrackTitle,
    this.sasCode,
    this.transportLabel,
  });

  final TransferState phase;
  final TransferProgressSnapshot progress;
  final String albumTitle;
  final String artistName;
  final bool isSending;
  final String? peerName;
  final String? currentTrackTitle;
  final String? sasCode;
  final String? transportLabel;

  @override
  Widget build(BuildContext context) {
    final isVerifying = phase == TransferState.verifying;
    final accent = isVerifying ? BurnColors.statusSuccess : BurnColors.laserAmber;
    final pct = (progress.fraction * 100).round().clamp(0, 100);
    final trackNum = progress.fileCount > 0
        ? (progress.currentFileIndex + 1).clamp(1, progress.fileCount)
        : 0;

    return Column(
      key: const Key('burn_laser_progress_stage'),
      mainAxisSize: MainAxisSize.min,
      children: [
        // Transport & phase pill
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: accent.withValues(alpha: 0.45)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                isVerifying ? Icons.verified_rounded : Icons.bolt_rounded,
                size: 14,
                color: accent,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  isVerifying
                      ? 'VERIFYING SHA-256 CHECKSUMS'
                      : (isSending ? 'BURNING CD-R' : 'RECEIVING CD-R') +
                          (transportLabel != null ? ' • $transportLabel' : ''),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: BurnTextStyles.rackLabel.copyWith(
                    fontSize: 10.5,
                    color: accent,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        // Spinning optical CD-R filling radially from inner hub to outer rim
        Stack(
          alignment: Alignment.center,
          children: [
            SpinningCdDisc(
              key: const Key('burn_progress_cd_disc'),
              size: 224,
              isSpinning: phase == TransferState.burning || isVerifying,
              spinDuration: const Duration(milliseconds: 2800),
              isBlankCdr: true,
              burnProgress: isVerifying ? 1.0 : progress.fraction,
              isLaserActive: phase == TransferState.burning,
              accentColor: accent,
              discLabel: albumTitle.toUpperCase(),
            ),
            // Crisp percentage badge below the spindle hub
            Positioned(
              bottom: 34,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
                decoration: BoxDecoration(
                  color: BurnColors.cabinetBg.withValues(alpha: 0.88),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: accent.withValues(alpha: 0.7)),
                ),
                child: Text(
                  '$pct%',
                  key: const Key('burn_progress_percent'),
                  style: BurnTextStyles.deckReadout.copyWith(
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    color: accent,
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Text(
          albumTitle,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 19,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          peerName != null && peerName!.isNotEmpty
              ? '$artistName • ${isSending ? "to" : "from"} $peerName'
              : artistName,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 13.5,
            color: BurnColors.textSecondary,
          ),
        ),
        const SizedBox(height: 12),
        // Current track progress label
        Text(
          isVerifying
              ? 'Checking integrity of all ${progress.fileCount} tracks…'
              : progress.fileCount > 0
                  ? 'Track $trackNum of ${progress.fileCount}'
                      '${currentTrackTitle != null && currentTrackTitle!.isNotEmpty ? " • $currentTrackTitle" : ""}'
                  : 'Preparing track stream…',
          key: const Key('burn_progress_track_label'),
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
            color: BurnColors.textPrimary,
          ),
        ),
        const SizedBox(height: 14),
        // Telemetry strip: Speed | ETA | Bytes
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: BurnColors.cabinetSurface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: BurnColors.cabinetBorder),
          ),
          child: Row(
            children: [
              Expanded(
                child: _MetricReadout(
                  label: 'SPEED',
                  value: formatSpeedMbPerSec(progress.megabytesPerSecond),
                  valueKey: const Key('burn_metric_speed'),
                ),
              ),
              Container(width: 1, height: 28, color: BurnColors.cabinetBorder),
              Expanded(
                child: _MetricReadout(
                  label: 'ETA',
                  value: isVerifying ? 'Finalizing' : formatEta(progress.eta),
                  valueKey: const Key('burn_metric_eta'),
                ),
              ),
              Container(width: 1, height: 28, color: BurnColors.cabinetBorder),
              Expanded(
                child: _MetricReadout(
                  label: 'DATA',
                  value:
                      '${formatBytes(progress.transferredBytes)} / ${formatBytes(progress.totalBytes)}',
                  valueKey: const Key('burn_metric_bytes'),
                ),
              ),
            ],
          ),
        ),
        // Optional 6-digit SAS verification badge for non-OOB Radar/LAN transfers
        if (sasCode != null && sasCode!.isNotEmpty) ...[
          const SizedBox(height: 12),
          Container(
            key: const Key('burn_sas_badge'),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: BurnColors.laserCyanDim,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: BurnColors.laserCyan.withValues(alpha: 0.4),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.verified_user_outlined,
                  size: 18,
                  color: BurnColors.laserCyan,
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'SECURITY VERIFICATION CODE (SAS)',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: BurnTextStyles.rackLabel.copyWith(
                          fontSize: 9.5,
                          color: BurnColors.laserCyan,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        formatSasCode(sasCode!),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: BurnTextStyles.sasCode.copyWith(fontSize: 18),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 10),
        Text(
          isVerifying
              ? 'Committing verified album atomically to your A–Z shelf'
              : 'You can hold your phones naturally while burning finishes.',
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 12,
            color: BurnColors.textMuted,
          ),
        ),
      ],
    );
  }
}

class _MetricReadout extends StatelessWidget {
  const _MetricReadout({
    required this.label,
    required this.value,
    this.valueKey,
  });

  final String label;
  final String value;
  final Key? valueKey;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: BurnTextStyles.rackLabel.copyWith(
            fontSize: 9.5,
            color: BurnColors.textMuted,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          value,
          key: valueKey,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: BurnTextStyles.deckReadout.copyWith(fontSize: 12.5),
        ),
      ],
    );
  }
}
