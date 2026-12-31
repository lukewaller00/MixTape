import 'dart:io';
import 'dart:typed_data';

import 'package:burn_transport/burn_transport.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/theme.dart';
import '../domain/transfer_models.dart';
import '../domain/transfer_state.dart';
import 'widgets/burn_laser_ring.dart';
import 'widgets/burn_status_cards.dart';
import 'widgets/duplicate_album_dialog.dart';
import 'widgets/nearby_radar_panel.dart';
import 'widgets/proximity_lock_on_overlay.dart';

/// UI snapshot rendered by [BurnSessionView]. Designed to mirror `BurnController`
/// state cleanly while remaining independently widget-testable across every
/// transfer phase (`docs/PRD.md` §4 Journey C, `docs/WORK_ORDERS.md` WO-4).
@immutable
class BurnUiSnapshot {
  const BurnUiSnapshot({
    required this.phase,
    required this.isSending,
    this.albumId,
    this.albumTitle = '',
    this.artistName = '',
    this.trackCount = 0,
    this.totalBytes = 0,
    this.coverFile,
    this.coverBytes,
    this.peerName,
    this.triggerTier,
    this.distanceMeters,
    this.transportLabel,
    this.sasCode,
    this.progress = TransferProgressSnapshot.zero,
    this.currentTrackTitle,
    this.peers = const [],
    this.pendingOffer,
    this.isDuplicateOffer = false,
    this.qrPayload,
    this.endpointHint,
    this.hotspotSsid,
    this.needsPermissions = false,
    this.permissionsPermanentlyDenied = false,
    this.permissionRationale,
    this.autoAcceptReceive = false,
    this.resumeFileIndex = 0,
    this.completedAlbumId,
    this.failure,
    this.statusDetail,
  });

  final TransferState phase;
  final bool isSending;
  final String? albumId;
  final String albumTitle;
  final String artistName;
  final int trackCount;
  final int totalBytes;
  final File? coverFile;
  final Uint8List? coverBytes;
  final String? peerName;
  final String? triggerTier;
  final double? distanceMeters;
  final String? transportLabel;
  final String? sasCode;
  final TransferProgressSnapshot progress;
  final String? currentTrackTitle;
  final List<DiscoveredPeer> peers;
  final AlbumOfferManifest? pendingOffer;
  final bool isDuplicateOffer;
  final String? qrPayload;
  final String? endpointHint;
  final String? hotspotSsid;
  final bool needsPermissions;
  final bool permissionsPermanentlyDenied;
  final String? permissionRationale;
  final bool autoAcceptReceive;
  final int resumeFileIndex;
  final String? completedAlbumId;
  final TransferFailure? failure;
  final String? statusDetail;
}

/// Hero Burn & Receive CD presentation view supporting every state in the
/// BurnDrop transfer state machine:
/// - `readyToBurn` (Sender armed + Nearby Radar + Show QR)
/// - `readyToReceive` (Blank CD modal + Nearby Radar + Scan QR)
/// - `proximityLockOn` / `bleHandshake` / `transportNegotiation` / `dataPlaneConnecting`
/// - Incoming offer preview + iOS OGG/Opus warning + Duplicate album dialog
/// - `burning` / `verifying` (radial CD-R laser ring + MB/s + ETA + SAS)
/// - `pausedResumable` (exact byte-offset resume banner)
/// - `completed` (SHA-256 verified + Play Album / View in Shelf)
/// - `failed` (graceful retry & QR fallback)
class BurnSessionView extends StatelessWidget {
  const BurnSessionView({
    super.key,
    required this.snapshot,
    required this.onClose,
    required this.onCancelTransfer,
    required this.onSelectPeer,
    required this.onOpenQrSheet,
    required this.onRequestPermissions,
    required this.onAcceptOffer,
    required this.onDeclineOffer,
    required this.onDuplicateChoice,
    required this.onResumeTransfer,
    required this.onDiscardPaused,
    required this.onRetry,
    this.onToggleAutoAccept,
    this.onEnableOffGridHotspot,
    this.onPlayCompletedAlbum,
    this.onViewInShelf,
    this.onBurnAnother,
    this.embedded = false,
    this.bottomInset = 0,
  });

  final BurnUiSnapshot snapshot;
  final VoidCallback onClose;
  final VoidCallback onCancelTransfer;
  final ValueChanged<DiscoveredPeer> onSelectPeer;
  final VoidCallback onOpenQrSheet;
  final VoidCallback onRequestPermissions;
  final VoidCallback onAcceptOffer;
  final VoidCallback onDeclineOffer;
  final ValueChanged<DuplicateAlbumChoice> onDuplicateChoice;
  final VoidCallback onResumeTransfer;
  final VoidCallback onDiscardPaused;
  final VoidCallback onRetry;
  final ValueChanged<bool>? onToggleAutoAccept;
  final VoidCallback? onEnableOffGridHotspot;
  final ValueChanged<String>? onPlayCompletedAlbum;
  final VoidCallback? onViewInShelf;
  final VoidCallback? onBurnAnother;

  /// When `true`, renders only the scrollable transfer stage without an outer
  /// `Scaffold` or `AppBar` (for embedding inside [TransferHubView]).
  final bool embedded;
  final double bottomInset;

  @override
  Widget build(BuildContext context) {
    final showLockOnRipple = snapshot.phase == TransferPhase.proximityLockOn ||
        snapshot.phase == TransferPhase.bleHandshake ||
        (snapshot.phase == TransferPhase.transportNegotiation &&
            snapshot.pendingOffer == null);

    final stageStack = _buildStageStack(context, showLockOnRipple);
    if (embedded) {
      return stageStack;
    }

    return Scaffold(
      backgroundColor: BurnColors.cabinetBg,
      appBar: AppBar(
        leading: IconButton(
          key: const Key('burn_close_btn'),
          tooltip: 'Close',
          onPressed: () {
            BurnHaptics.tap();
            onClose();
          },
          icon: const Icon(Icons.close_rounded),
        ),
        title: Text(
          snapshot.isSending ? 'BURN COPY' : 'RECEIVE CD',
          style: BurnTextStyles.rackLabel.copyWith(fontSize: 12.5),
        ),
        centerTitle: true,
        actions: [
          if (snapshot.phase == TransferPhase.readyToBurn ||
              snapshot.phase == TransferPhase.readyToReceive ||
              snapshot.phase == TransferPhase.pausedResumable)
            TextButton.icon(
              key: const Key('burn_header_qr_btn'),
              onPressed: () {
                BurnHaptics.tap();
                onOpenQrSheet();
              },
              icon: const Icon(Icons.qr_code_2_rounded, size: 19),
              label: Text(snapshot.isSending ? 'Burn Code' : 'Scan QR'),
            ),
        ],
      ),
      body: stageStack,
    );
  }

  Widget _buildStageStack(BuildContext context, bool showLockOnRipple) {
    final safeBottom =
        embedded ? bottomInset : MediaQuery.paddingOf(context).bottom;
    return Stack(
      fit: StackFit.expand,
      children: [
        // Main scrollable stage constrained cleanly on wider viewports
        Positioned.fill(
          child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                BurnSpace.s250,
                showLockOnRipple ? 116 : BurnSpace.s150,
                BurnSpace.s250,
                BurnSpace.s400 + safeBottom,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: (constraints.maxHeight -
                          (showLockOnRipple ? 116 : BurnSpace.s150) -
                          BurnSpace.s400 -
                          safeBottom)
                      .clamp(0.0, double.infinity),
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 480),
                    child: _buildPhaseBody(context),
                  ),
                ),
              ),
            ),
          ),
        ),
        // NameDrop-style head-to-head magnetic ripple overlay
        if (showLockOnRipple)
          Positioned.fill(
            child: IgnorePointer(
              child: ProximityLockOnOverlay(
                peerName: snapshot.peerName ?? '',
                distanceMeters: snapshot.distanceMeters,
                triggerTier: snapshot.triggerTier,
                isSending: snapshot.isSending,
                statusLabel: _lockOnStatusText(),
              ),
            ),
          ),
      ],
    );
  }

  String _lockOnStatusText() {
    if (snapshot.statusDetail != null && snapshot.statusDetail!.isNotEmpty) {
      return snapshot.statusDetail!;
    }
    return switch (snapshot.phase) {
      TransferPhase.proximityLockOn => 'Magnetic lock-on confirmed…',
      TransferPhase.bleHandshake => 'Exchanging X25519 session keys…',
      TransferPhase.transportNegotiation => 'Negotiating fastest Wi-Fi link…',
      _ => 'Connecting…',
    };
  }

  Widget _buildPhaseBody(BuildContext context) {
    // Incoming offer review (Receiver side) takes priority when present
    if (!snapshot.isSending &&
        snapshot.pendingOffer != null &&
        (snapshot.phase == TransferPhase.transportNegotiation ||
            snapshot.phase == TransferPhase.dataPlaneConnecting ||
            snapshot.phase == TransferPhase.readyToReceive)) {
      if (snapshot.isDuplicateOffer) {
        return _buildDuplicateInlineStage(context, snapshot.pendingOffer!);
      }
      return Column(
        children: [
          IncomingOfferCard(
            manifest: snapshot.pendingOffer!,
            senderName: snapshot.peerName ??
                snapshot.pendingOffer!.burnedFromName ??
                'Nearby Friend',
            coverBytes: snapshot.coverBytes,
            sasCode: snapshot.sasCode,
            onAccept: onAcceptOffer,
            onDecline: onDeclineOffer,
          ),
        ],
      );
    }

    return switch (snapshot.phase) {
      TransferState.readyToBurn ||
      TransferState.idle ||
      TransferState.cancelled when snapshot.isSending =>
        _buildReadyToBurn(),
      TransferState.readyToReceive ||
      TransferState.idle ||
      TransferState.cancelled ||
      TransferState.readyToBurn =>
        _buildReadyToReceive(),
      TransferState.proximityLockOn ||
      TransferState.bleHandshake ||
      TransferState.transportNegotiation ||
      TransferState.dataPlaneConnecting =>
        _buildConnectingStage(),
      TransferState.burning || TransferState.verifying => _buildBurningStage(),
      TransferState.pausedResumable => _buildPausedStage(),
      TransferState.completed => _buildCompletedStage(),
      TransferState.failed => _buildFailedStage(),
    };
  }

  Widget _buildReadyToBurn() {
    final title = snapshot.albumTitle.isNotEmpty ? snapshot.albumTitle : 'Selected Album';
    final artist = snapshot.artistName.isNotEmpty ? snapshot.artistName : 'Local Library';
    final palette = AlbumVisualPalette.fromMetadata(title, artist);

    return Column(
      key: const Key('burn_ready_send_stage'),
      children: [
        // Borderless tonal head-to-head touch cue
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: BurnSpace.s200,
            vertical: BurnSpace.s150,
          ),
          decoration: BoxDecoration(
            color: BurnColors.cabinetSurface,
            borderRadius: BorderRadius.circular(BurnRadius.md),
          ),
          child: const Row(
            children: [
              Icon(Icons.nfc_rounded, color: BurnColors.laserAmber, size: 20),
              SizedBox(width: BurnSpace.s150),
              Expanded(
                child: Text(
                  'Touch top edges with your friend\'s phone to lock on and burn.',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: BurnColors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: BurnSpace.s300),
        // Armed album jewel case preview with subtle cover-derived ambient glow
        Stack(
          alignment: Alignment.center,
          children: [
            Container(
              width: 224,
              height: 224,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    palette.accent.withValues(alpha: 0.14),
                    Colors.transparent,
                  ],
                  stops: const [0.0, 1.0],
                ),
              ),
            ),
            JewelCaseArt(
              albumTitle: title,
              artistName: artist,
              coverFile: snapshot.coverFile,
              coverBytes: snapshot.coverBytes,
              isBurnedCd: false,
              size: 160,
              borderRadius: BurnRadius.sm,
            ),
          ],
        ),
        const SizedBox(height: BurnSpace.s200),
        Text(
          title,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.3,
          ),
        ),
        const SizedBox(height: BurnSpace.s050),
        Text(
          '$artist · ${snapshot.trackCount} tracks · ${formatBytes(snapshot.totalBytes)}',
          textAlign: TextAlign.center,
          style: BurnTextStyles.deckReadoutMuted,
        ),
        const SizedBox(height: BurnSpace.s300),
        // Prominent QR Burn Code fallback CTA
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            key: const Key('burn_show_qr_cta'),
            onPressed: () {
              BurnHaptics.tap();
              onOpenQrSheet();
            },
            icon: const Icon(Icons.qr_code_2_rounded, size: 20),
            label: const Text('Show Burn Code (QR)'),
          ),
        ),
        if (onEnableOffGridHotspot != null && snapshot.hotspotSsid == null) ...[
          const SizedBox(height: BurnSpace.s150),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              key: const Key('burn_start_hotspot_cta'),
              onPressed: () {
                BurnHaptics.tap();
                onEnableOffGridHotspot!();
              },
              icon: const Icon(Icons.wifi_tethering_rounded, size: 19),
              label: const Text('Start Off-Grid Hotspot (No Wi-Fi)'),
            ),
          ),
        ],
        if (snapshot.hotspotSsid != null) ...[
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: BurnColors.laserCyanDim,
              borderRadius: BorderRadius.circular(11),
              border: Border.all(
                color: BurnColors.laserCyan.withValues(alpha: 0.45),
              ),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.wifi_tethering_rounded,
                  size: 17,
                  color: BurnColors.laserCyan,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Off-Grid Hotspot Active: ${snapshot.hotspotSsid}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: BurnColors.laserCyan,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        if (snapshot.needsPermissions) ...[
          const SizedBox(height: 14),
          PermissionRationaleCard(
            onRequestPermissions: onRequestPermissions,
            permanentlyDenied: snapshot.permissionsPermanentlyDenied,
            rationaleDetail: snapshot.permissionRationale,
          ),
        ],
        const SizedBox(height: BurnSpace.s300),
        NearbyRadarPanel(
          peers: snapshot.peers,
          isSending: true,
          onSelectPeer: onSelectPeer,
        ),
      ],
    );
  }

  Widget _buildReadyToReceive() {
    return Column(
      key: const Key('burn_ready_receive_stage'),
      children: [
        Stack(
          alignment: Alignment.center,
          children: [
            Container(
              width: 240,
              height: 240,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    BurnColors.laserCyan.withValues(alpha: 0.12),
                    Colors.transparent,
                  ],
                  stops: const [0.0, 1.0],
                ),
              ),
            ),
            const SpinningCdDisc(
              key: Key('blank_cd_disc'),
              size: 176,
              isSpinning: true,
              spinDuration: Duration(seconds: 14),
              isBlankCdr: true,
              accentColor: BurnColors.laserCyan,
              discLabel: 'BLANK CD-R • READY',
            ),
          ],
        ),
        const SizedBox(height: BurnSpace.s200),
        const Text(
          'BLANK CD INSERTED',
          style: BurnTextStyles.rackLabel,
        ),
        const SizedBox(height: BurnSpace.s100),
        const Text(
          'Ready to Receive',
          style: TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.5,
          ),
        ),
        const SizedBox(height: BurnSpace.s100),
        const Text(
          'Bring the top of your phone close to a friend\'s phone, tap their device in Nearby Radar, or scan their Burn Code.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 14,
            height: 1.43,
            color: BurnColors.textSecondary,
          ),
        ),
        const SizedBox(height: BurnSpace.s300),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            key: const Key('receive_scan_qr_cta'),
            style: FilledButton.styleFrom(
              backgroundColor: BurnColors.laserCyan,
              foregroundColor: const Color(0xFF00201E),
            ),
            onPressed: () {
              BurnHaptics.tap();
              onOpenQrSheet();
            },
            icon: const Icon(Icons.qr_code_scanner_rounded, size: 20),
            label: const Text('Scan Burn Code (QR)'),
          ),
        ),
        if (onToggleAutoAccept != null) ...[
          const SizedBox(height: BurnSpace.s150),
          Material(
            color: BurnColors.cabinetSurface,
            clipBehavior: Clip.antiAlias,
            borderRadius: BorderRadius.circular(BurnRadius.sm),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: BurnSpace.s200,
                  vertical: BurnSpace.s050,
                ),
                child: SwitchListTile(
                  key: const Key('receive_auto_accept_switch'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Auto-accept on Blank CD screen',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  value: snapshot.autoAcceptReceive,
                  onChanged: onToggleAutoAccept,
                ),
              ),
            ),
          ),
        ],
        if (snapshot.needsPermissions) ...[
          const SizedBox(height: BurnSpace.s200),
          PermissionRationaleCard(
            onRequestPermissions: onRequestPermissions,
            permanentlyDenied: snapshot.permissionsPermanentlyDenied,
            rationaleDetail: snapshot.permissionRationale,
          ),
        ],
        const SizedBox(height: BurnSpace.s300),
        NearbyRadarPanel(
          peers: snapshot.peers,
          isSending: false,
          onSelectPeer: onSelectPeer,
        ),
      ],
    );
  }

  Widget _buildDuplicateInlineStage(
    BuildContext context,
    AlbumOfferManifest manifest,
  ) {
    return DuplicateAlbumDialog(
      albumTitle: manifest.albumTitle,
      artistName: manifest.artistName,
      senderName: snapshot.peerName ?? manifest.burnedFromName ?? 'Friend',
      trackCount: manifest.trackCount,
      onSelected: onDuplicateChoice,
    );
  }

  Widget _buildConnectingStage() {
    final accent = snapshot.isSending ? BurnColors.laserAmber : BurnColors.laserCyan;
    final detail = snapshot.statusDetail ??
        switch (snapshot.phase) {
          TransferPhase.proximityLockOn => 'Magnetic proximity locked on…',
          TransferPhase.bleHandshake => 'Performing X25519 key agreement…',
          TransferPhase.transportNegotiation => 'Waiting for friend to accept burn…',
          TransferPhase.dataPlaneConnecting =>
            snapshot.hotspotSsid != null
                ? 'Joining temporary Wi-Fi "${snapshot.hotspotSsid}"… Tap Join if prompted.'
                : 'Establishing encrypted high-speed Wi-Fi link…',
          _ => 'Connecting…',
        };

    return Column(
      key: const Key('burn_connecting_stage'),
      children: [
        const SizedBox(height: 16),
        SpinningCdDisc(
          size: 192,
          isSpinning: true,
          spinDuration: const Duration(seconds: 4),
          isBlankCdr: true,
          accentColor: accent,
          discLabel: 'LINKING…',
        ),
        const SizedBox(height: 22),
        Text(
          snapshot.albumTitle.isNotEmpty
              ? snapshot.albumTitle
              : (snapshot.peerName ?? 'Connecting Peer'),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Text(
          detail,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 13.5,
            height: 1.4,
            color: BurnColors.textSecondary,
          ),
        ),
        if (snapshot.sasCode != null && snapshot.sasCode!.isNotEmpty) ...[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: BurnColors.laserCyanDim,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: BurnColors.laserCyan.withValues(alpha: 0.45),
              ),
            ),
            child: Column(
              children: [
                Text(
                  'COMPARE CODE ON BOTH PHONES',
                  style: BurnTextStyles.rackLabel.copyWith(
                    fontSize: 9.5,
                    color: BurnColors.laserCyan,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  formatSasCode(snapshot.sasCode!),
                  style: BurnTextStyles.sasCode,
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 28),
        OutlinedButton.icon(
          key: const Key('burn_cancel_connecting_btn'),
          onPressed: onCancelTransfer,
          icon: const Icon(Icons.close_rounded, size: 18),
          label: const Text('Cancel'),
        ),
      ],
    );
  }

  Widget _buildBurningStage() {
    return Column(
      children: [
        const SizedBox(height: 8),
        BurnLaserProgressStage(
          phase: snapshot.phase,
          progress: snapshot.progress,
          albumTitle: snapshot.albumTitle.isNotEmpty
              ? snapshot.albumTitle
              : 'Album CD-R',
          artistName: snapshot.artistName,
          isSending: snapshot.isSending,
          peerName: snapshot.peerName,
          currentTrackTitle: snapshot.currentTrackTitle,
          sasCode: snapshot.sasCode,
          transportLabel: snapshot.transportLabel,
        ),
        const SizedBox(height: 22),
        if (snapshot.phase == TransferPhase.burning)
          OutlinedButton.icon(
            key: const Key('burn_cancel_active_btn'),
            style: OutlinedButton.styleFrom(
              foregroundColor: BurnColors.textSecondary,
            ),
            onPressed: onCancelTransfer,
            icon: const Icon(Icons.stop_circle_outlined, size: 18),
            label: const Text('Cancel Burn'),
          ),
      ],
    );
  }

  Widget _buildPausedStage() {
    return Column(
      key: const Key('burn_paused_stage'),
      children: [
        const SizedBox(height: 8),
        SpinningCdDisc(
          size: 168,
          isSpinning: false,
          isBlankCdr: true,
          burnProgress: snapshot.progress.fraction,
          accentColor: BurnColors.statusWarning,
          discLabel: 'PAUSED',
        ),
        const SizedBox(height: 16),
        PausedResumeBanner(
          albumTitle: snapshot.albumTitle.isNotEmpty
              ? snapshot.albumTitle
              : 'Interrupted Album Burn',
          progressFraction: snapshot.progress.fraction,
          resumeFileIndex: snapshot.resumeFileIndex,
          trackCount: snapshot.progress.fileCount > 0
              ? snapshot.progress.fileCount
              : snapshot.trackCount,
          peerName: snapshot.peerName,
          onResume: onResumeTransfer,
          onDiscard: onDiscardPaused,
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: onOpenQrSheet,
          icon: const Icon(Icons.qr_code_2_rounded, size: 18),
          label: Text(
            snapshot.isSending ? 'Show Burn Code to Resume' : 'Scan QR to Resume',
          ),
        ),
      ],
    );
  }

  Widget _buildCompletedStage() {
    final completedId = snapshot.completedAlbumId ?? snapshot.albumId;
    return Column(
      key: const Key('burn_completed_stage'),
      children: [
        const SizedBox(height: 12),
        SpinningCdDisc(
          size: 204,
          isSpinning: false,
          coverFile: snapshot.coverFile,
          coverBytes: snapshot.coverBytes,
          isBlankCdr: snapshot.coverFile == null && snapshot.coverBytes == null,
          burnProgress: 1.0,
          accentColor: BurnColors.statusSuccess,
        ),
        const SizedBox(height: 18),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: BurnColors.statusSuccess.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: BurnColors.statusSuccess.withValues(alpha: 0.5),
            ),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.verified_rounded,
                size: 16,
                color: BurnColors.statusSuccess,
              ),
              SizedBox(width: 6),
              Flexible(
                child: Text(
                  '100% SHA-256 VERIFIED',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.1,
                    color: BurnColors.statusSuccess,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        const Text(
          'Burn Complete!',
          style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 6),
        Text(
          snapshot.albumTitle.isNotEmpty
              ? '${snapshot.albumTitle} • ${snapshot.artistName}'
              : 'Album saved to your A–Z CD Shelf',
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 15,
            color: BurnColors.textSecondary,
          ),
        ),
        if (!snapshot.isSending && snapshot.peerName != null) ...[
          const SizedBox(height: 12),
          CdrProvenanceBadge(
            burnedFromName: snapshot.peerName,
            burnedAt: DateTime.now(),
          ),
        ],
        const SizedBox(height: 26),
        if (!snapshot.isSending &&
            completedId != null &&
            onPlayCompletedAlbum != null) ...[
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              key: const Key('burn_complete_play_btn'),
              onPressed: () {
                BurnHaptics.tap();
                onPlayCompletedAlbum!(completedId);
              },
              icon: const Icon(Icons.play_arrow_rounded, size: 22),
              label: const Text('Play Album'),
            ),
          ),
          const SizedBox(height: 10),
        ],
        if (snapshot.isSending && onBurnAnother != null) ...[
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              key: const Key('burn_complete_another_btn'),
              onPressed: () {
                BurnHaptics.tap();
                onBurnAnother!();
              },
              icon: const Icon(Icons.album_rounded, size: 20),
              label: const Text('Burn Another Copy'),
            ),
          ),
          const SizedBox(height: 10),
        ],
        SizedBox(
          width: double.infinity,
          child: OutlinedButton(
            key: const Key('burn_complete_shelf_btn'),
            onPressed: () {
              BurnHaptics.tap();
              (onViewInShelf ?? onClose)();
            },
            child: const Text('View in Shelf'),
          ),
        ),
      ],
    );
  }

  Widget _buildFailedStage() {
    final failure = snapshot.failure;
    final headline = failure?.code.wireName.replaceAll('_', ' ') ?? 'TRANSFER INTERRUPTED';
    final message = failure?.message ??
        'Could not complete the transfer. No partial or corrupt album was added to your shelf.';

    return Column(
      key: const Key('burn_failed_stage'),
      children: [
        const SizedBox(height: 20),
        Container(
          width: 72,
          height: 72,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: BurnColors.statusError.withValues(alpha: 0.14),
            border: Border.all(
              color: BurnColors.statusError.withValues(alpha: 0.45),
            ),
          ),
          child: const Icon(
            Icons.error_outline_rounded,
            size: 36,
            color: BurnColors.statusError,
          ),
        ),
        const SizedBox(height: 16),
        Text(
          headline,
          style: BurnTextStyles.rackLabel.copyWith(color: BurnColors.statusError),
        ),
        const SizedBox(height: 6),
        const Text(
          'Burn Could Not Finish',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 10),
        Text(
          message,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 13.5,
            height: 1.45,
            color: BurnColors.textSecondary,
          ),
        ),
        const SizedBox(height: 24),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            key: const Key('burn_retry_btn'),
            onPressed: () {
              BurnHaptics.tap();
              onRetry();
            },
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Try Again'),
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            key: const Key('burn_failed_qr_btn'),
            onPressed: onOpenQrSheet,
            icon: const Icon(Icons.qr_code_2_rounded, size: 18),
            label: Text(
              snapshot.isSending ? 'Use Burn Code (QR)' : 'Scan Burn Code (QR)',
            ),
          ),
        ),
      ],
    );
  }
}
