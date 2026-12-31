import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/providers.dart';
import '../../../app/router.dart';
import '../../../core/models/models.dart';
import '../../../core/theme/theme.dart';
import '../data/burn_data.dart';
import '../domain/burn_domain.dart';
import 'burn_session_view.dart';
import 'widgets/burn_status_cards.dart';
import 'widgets/duplicate_album_dialog.dart';
import 'widgets/qr_burn_sheet.dart';

/// Maps a live [BurnSessionState] from [burnControllerProvider] onto a pure
/// [BurnUiSnapshot] rendered by [BurnSessionView].
BurnUiSnapshot burnUiSnapshotFromState(
  BurnSessionState s, {
  required bool fallbackIsSending,
  String? fallbackAlbumId,
}) {
  final coverPath = s.coverFilePath;
  final coverFile =
      (coverPath != null && coverPath.isNotEmpty) ? File(coverPath) : null;
  final pending = s.pendingOffer;
  final isSending = s.direction != null ? s.isSending : fallbackIsSending;

  return BurnUiSnapshot(
    phase: s.state,
    isSending: isSending,
    albumId: s.albumId ?? fallbackAlbumId,
    albumTitle: s.albumTitle ?? pending?.offer.manifest.albumTitle ?? '',
    artistName: s.artistName ?? pending?.offer.manifest.artistName ?? '',
    trackCount: s.trackCount > 0
        ? s.trackCount
        : (pending?.offer.manifest.trackCount ?? s.progress.fileCount),
    totalBytes: s.totalBytes > 0
        ? s.totalBytes
        : (pending?.offer.manifest.totalBytes ?? s.progress.totalBytes),
    coverFile: coverFile,
    coverBytes: s.coverBytes ?? pending?.offer.coverBytes,
    peerName: s.peerName ?? pending?.peerName,
    triggerTier: s.proximityTriggerTier,
    distanceMeters: s.proximityDistanceMeters,
    transportLabel: s.transportLabel,
    sasCode: s.sasCode ?? pending?.sasCode,
    progress: s.progress,
    currentTrackTitle: s.progress.currentTrackTitle.isNotEmpty
        ? s.progress.currentTrackTitle
        : null,
    peers: s.discoveredPeers,
    pendingOffer: pending?.offer.manifest,
    isDuplicateOffer: pending?.isDuplicate ?? false,
    qrPayload: s.qrPayload,
    endpointHint: s.endpointHint,
    hotspotSsid: s.hotspotSsid,
    needsPermissions: s.needsPermissions,
    permissionsPermanentlyDenied: s.permissionStatus?.permanentlyDenied ?? false,
    permissionRationale: s.permissionStatus?.rationale,
    autoAcceptReceive: s.autoAcceptReceive,
    resumeFileIndex: s.resumeFileIndex,
    completedAlbumId: s.completedAlbum?.id ?? s.albumId,
    failure: s.failure,
    statusDetail: s.statusDetail,
  );
}

/// Live Riverpod-wired Sender screen (`/burn/:albumId`) supporting head-to-head
/// proximity lock-on, Nearby Radar, Same-Wi-Fi, Off-Grid Hotspot, and QR Burn Code.
class BurnSendScreen extends ConsumerStatefulWidget {
  const BurnSendScreen({
    super.key,
    required this.albumId,
    this.resumeSessionId,
  });

  final String albumId;
  final String? resumeSessionId;

  @override
  ConsumerState<BurnSendScreen> createState() => _BurnSendScreenState();
}

class _BurnSendScreenState extends ConsumerState<BurnSendScreen> {
  TransferState? _lastHapticState;
  int _lastHapticTrackIndex = -1;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        ref.read(burnControllerProvider.notifier).armSend(
              widget.albumId,
              resumeSessionId: widget.resumeSessionId,
            ),
      );
    });
  }

  Future<void> _closeScreen() async {
    final controller = ref.read(burnControllerProvider.notifier);
    final current = ref.read(burnControllerProvider);
    if (current.state == TransferState.burning ||
        current.state == TransferState.verifying) {
      await controller.cancelTransfer();
    } else if (current.state != TransferState.pausedResumable) {
      await controller.resetToIdle();
    }
    if (mounted && context.canPop()) {
      context.pop();
    }
  }

  void _openQrDisplay(BurnSessionState state) {
    final qr = state.qrPayload;
    if (qr == null || qr.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Preparing Burn Code…')),
      );
      return;
    }
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (_) => QrBurnDisplaySheet(
          qrPayload: qr,
          albumTitle: state.albumTitle ?? 'Album CD-R',
          endpointHint: state.endpointHint,
          hotspotSsid: state.hotspotSsid,
        ),
      ),
    );
  }

  void _triggerStateHaptics(BurnSessionState next) {
    if (_lastHapticState != next.state) {
      _lastHapticState = next.state;
      if (next.state == TransferState.proximityLockOn) {
        unawaited(BurnHaptics.lockOnPulse());
      } else if (next.state == TransferState.completed) {
        unawaited(BurnHaptics.burnComplete());
      } else if (next.state == TransferState.failed ||
          next.state == TransferState.pausedResumable) {
        unawaited(BurnHaptics.alert());
      }
    }
    if (next.state == TransferState.burning &&
        next.progress.currentFileIndex != _lastHapticTrackIndex) {
      _lastHapticTrackIndex = next.progress.currentFileIndex;
      unawaited(BurnHaptics.trackBurned());
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<BurnSessionState>(burnControllerProvider, (_, next) {
      _triggerStateHaptics(next);
    });

    final burnState = ref.watch(burnControllerProvider);
    final controller = ref.read(burnControllerProvider.notifier);
    final snapshot = burnUiSnapshotFromState(
      burnState,
      fallbackIsSending: true,
      fallbackAlbumId: widget.albumId,
    );

    final supportsHotspot = Platform.isAndroid &&
        (burnState.capabilities?.hasLocalOnlyHotspot ?? true);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          unawaited(_closeScreen());
        }
      },
      child: BurnSessionView(
        snapshot: snapshot,
        onClose: () => unawaited(_closeScreen()),
        onCancelTransfer: () => unawaited(controller.cancelTransfer()),
        onSelectPeer: (peer) => unawaited(controller.selectPeer(peer)),
        onOpenQrSheet: () => _openQrDisplay(burnState),
        onEnableOffGridHotspot: supportsHotspot
            ? () => unawaited(controller.enableOffGridHotspotForSend())
            : null,
        onRequestPermissions: () => unawaited(controller.requestPermissions()),
        onAcceptOffer: () => controller.acceptPendingOffer(),
        onDeclineOffer: () => controller.declinePendingOffer(),
        onDuplicateChoice: (_) {},
        onResumeTransfer: () => unawaited(controller.resumePausedTransfer()),
        onDiscardPaused: () => unawaited(controller.discardPausedSession()),
        onRetry: () => unawaited(controller.retryLastAction()),
        onBurnAnother: () => unawaited(controller.armSend(widget.albumId)),
        onViewInShelf: () => unawaited(_closeScreen()),
      ),
    );
  }
}

/// Live Riverpod-wired Receiver screen (`/receive`) presenting the tactile
/// **"Blank CD / Ready to Receive"** modal, Nearby Radar, QR scanner fallback,
/// incoming offer preview with iOS codec warning, duplicate album dialog,
/// synchronized CD-R laser burn ring, and direct playback upon completion.
class BurnReceiveScreen extends ConsumerStatefulWidget {
  const BurnReceiveScreen({
    super.key,
    this.resumeSessionId,
    this.embedded = false,
  });

  final String? resumeSessionId;
  final bool embedded;

  @override
  ConsumerState<BurnReceiveScreen> createState() => _BurnReceiveScreenState();
}

class _BurnReceiveScreenState extends ConsumerState<BurnReceiveScreen> {
  TransferState? _lastHapticState;
  int _lastHapticTrackIndex = -1;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final controller = ref.read(burnControllerProvider.notifier);
      final current = ref.read(burnControllerProvider);
      if (widget.resumeSessionId != null &&
          current.state == TransferState.pausedResumable &&
          current.sessionId == widget.resumeSessionId) {
        unawaited(controller.resumePausedTransfer());
      } else {
        unawaited(controller.armReceive(autoAccept: widget.resumeSessionId != null));
      }
    });
  }

  Future<void> _closeScreen() async {
    final controller = ref.read(burnControllerProvider.notifier);
    final current = ref.read(burnControllerProvider);
    if (current.state == TransferState.burning ||
        current.state == TransferState.verifying) {
      await controller.cancelTransfer();
    } else if (current.state != TransferState.pausedResumable) {
      await controller.resetToIdle();
    }
    if (mounted && context.canPop()) {
      context.pop();
    }
  }

  void _openQrScanner() {
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (sheetCtx) => QrBurnScannerSheet(
          onCodeScanned: (code) {
            Navigator.of(sheetCtx).pop();
            unawaited(
              ref.read(burnControllerProvider.notifier).connectWithQrCode(code),
            );
          },
        ),
      ),
    );
  }

  Future<void> _playCompletedAlbum(String albumId) async {
    final detail = await ref.read(libraryRepositoryProvider).getAlbum(albumId);
    if (!mounted) return;
    await ref.read(burnControllerProvider.notifier).resetToIdle();
    if (!mounted) return;
    if (detail != null) {
      await ref.read(playbackControllerProvider).playAlbum(detail);
      if (!mounted) return;
      context.go(BurnRoutes.shelf);
      unawaited(context.push(BurnRoutes.nowPlaying));
    } else {
      context.go(BurnRoutes.shelf);
    }
  }

  void _triggerStateHaptics(BurnSessionState next) {
    if (_lastHapticState != next.state) {
      _lastHapticState = next.state;
      if (next.state == TransferState.proximityLockOn) {
        unawaited(BurnHaptics.lockOnPulse());
      } else if (next.state == TransferState.completed) {
        unawaited(BurnHaptics.burnComplete());
      } else if (next.state == TransferState.failed ||
          next.state == TransferState.pausedResumable) {
        unawaited(BurnHaptics.alert());
      }
    }
    if (next.state == TransferState.burning &&
        next.progress.currentFileIndex != _lastHapticTrackIndex) {
      _lastHapticTrackIndex = next.progress.currentFileIndex;
      unawaited(BurnHaptics.trackBurned());
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<BurnSessionState>(burnControllerProvider, (_, next) {
      _triggerStateHaptics(next);
    });

    final burnState = ref.watch(burnControllerProvider);
    final controller = ref.read(burnControllerProvider.notifier);
    final snapshot = burnUiSnapshotFromState(
      burnState,
      fallbackIsSending: false,
    );

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          unawaited(_closeScreen());
        }
      },
      child: BurnSessionView(
        embedded: widget.embedded,
        snapshot: snapshot,
        onClose: () => unawaited(_closeScreen()),
        onCancelTransfer: () => unawaited(controller.cancelTransfer()),
        onSelectPeer: (peer) => unawaited(controller.selectPeer(peer)),
        onOpenQrSheet: _openQrScanner,
        onRequestPermissions: () => unawaited(controller.requestPermissions()),
        onAcceptOffer: () => controller.acceptPendingOffer(),
        onDeclineOffer: () => controller.declinePendingOffer(),
        onDuplicateChoice: (choice) {
          switch (choice) {
            case DuplicateAlbumChoice.keepBoth:
              controller.acceptPendingOffer(
                duplicatePolicy: DuplicatePolicy.keepBoth,
              );
            case DuplicateAlbumChoice.replace:
              controller.acceptPendingOffer(
                duplicatePolicy: DuplicatePolicy.replace,
              );
            case DuplicateAlbumChoice.cancel:
              controller.declinePendingOffer();
          }
        },
        onToggleAutoAccept: controller.setAutoAcceptReceive,
        onResumeTransfer: () => unawaited(controller.resumePausedTransfer()),
        onDiscardPaused: () => unawaited(controller.discardPausedSession()),
        onRetry: () => unawaited(controller.retryLastAction()),
        onPlayCompletedAlbum: (albumId) =>
            unawaited(_playCompletedAlbum(albumId)),
        onViewInShelf: () => unawaited(_closeScreen()),
      ),
    );
  }
}

/// Docked resumable-transfer banner shown at the top of the CD Shelf whenever
/// an interrupted `PausedResumable` burn session exists in SQLite.
class ShelfResumableBurnBanner extends ConsumerWidget {
  const ShelfResumableBurnBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sessionsAsync = ref.watch(resumableSessionsProvider);
    final sessions = sessionsAsync.valueOrNull ?? const <TransferSessionRecord>[];
    if (sessions.isEmpty) {
      return const SizedBox.shrink();
    }

    final latest = sessions.first;
    final fraction = latest.totalBytes > 0
        ? (latest.bytesTransferred / latest.totalBytes).clamp(0.0, 1.0)
        : 0.0;

    return PausedResumeBanner(
      albumTitle: latest.albumTitle,
      progressFraction: fraction,
      resumeFileIndex: latest.resumeFileIndex,
      peerName: latest.peerName,
      onResume: () {
        if (latest.direction == TransferDirection.send &&
            latest.albumId != null) {
          unawaited(
            context.push(
              BurnRoutes.burn(
                latest.albumId!,
                resumeSessionId: latest.sessionId,
              ),
            ),
          );
        } else {
          unawaited(
            context.push(BurnRoutes.receiveWithResume(latest.sessionId)),
          );
        }
      },
      onDiscard: () => unawaited(
        ref.read(burnControllerProvider.notifier).discardPausedSession(
              latest.sessionId,
            ),
      ),
    );
  }
}
