import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/providers.dart';
import '../../../app/router.dart';
import '../../../core/models/models.dart';
import '../../../core/storage/library_storage.dart';
import '../../../core/theme/theme.dart';
import '../../player/domain/playback_state.dart';
import '../data/burn_data.dart';
import '../domain/burn_domain.dart';
import 'burn_screens.dart';
import 'burn_session_view.dart';
import 'widgets/duplicate_album_dialog.dart';
import 'widgets/qr_burn_sheet.dart';

/// Active section inside the Receive tab's unified Send & Receive hub.
enum TransferHubSection { receive, send }

/// Pure presentation view for BurnDrop's **Send & Receive** tab with a clean
/// segmented switcher separating:
/// - **Receive**: Blank CD modal, Nearby Senders radar, Scan QR, Auto-accept
/// - **Send**: searchable A–Z album list to launch head-to-head CD-R burning
class TransferHubView extends StatefulWidget {
  const TransferHubView({
    super.key,
    required this.activeSection,
    required this.onSectionChanged,
    required this.receiveBody,
    required this.shelfSections,
    required this.onSendAlbum,
    this.lockSectionSwitch = false,
    this.resolveCoverFile,
    this.onOpenScanQr,
    this.resumableBanner,
    this.bottomInset = 0,
    this.onImportMusic,
  });

  final TransferHubSection activeSection;
  final ValueChanged<TransferHubSection> onSectionChanged;
  final bool lockSectionSwitch;
  final Widget receiveBody;
  final List<ArtistShelfSection> shelfSections;
  final File? Function(String? coverPath)? resolveCoverFile;
  final ValueChanged<Album> onSendAlbum;
  final VoidCallback? onOpenScanQr;
  final Widget? resumableBanner;
  final double bottomInset;
  final VoidCallback? onImportMusic;

  @override
  State<TransferHubView> createState() => _TransferHubViewState();
}

class _TransferHubViewState extends State<TransferHubView> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pageMargin = BurnBreakpoints.pageMargin(context);
    final isReceive = widget.activeSection == TransferHubSection.receive;

    return Scaffold(
      backgroundColor: BurnColors.cabinetBg,
      appBar: AppBar(
        titleSpacing: pageMargin,
        title: const Text(
          'Send & Receive',
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.3,
          ),
        ),
        actions: [
          if (isReceive && widget.onOpenScanQr != null)
            TextButton.icon(
              key: const Key('burn_header_qr_btn'),
              onPressed: () {
                BurnHaptics.tap();
                widget.onOpenScanQr!();
              },
              icon: const Icon(Icons.qr_code_scanner_rounded, size: 19),
              label: const Text('Scan QR'),
            ),
          const SizedBox(width: BurnSpace.s050),
        ],
      ),
      body: Column(
        children: [
          // 2-way segmented switcher separating Receive and Send sections
          Padding(
            padding: EdgeInsets.fromLTRB(
              pageMargin,
              BurnSpace.s100,
              pageMargin,
              BurnSpace.s150,
            ),
            child: Container(
              key: const Key('transfer_hub_mode_switcher'),
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: BurnColors.cabinetSurface,
                borderRadius: BorderRadius.circular(BurnRadius.pill),
                border: Border.all(color: BurnColors.cabinetHairline),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: _HubSegmentButton(
                      key: const Key('transfer_hub_receive_segment'),
                      icon: Icons.wifi_tethering_rounded,
                      label: 'Receive',
                      selected: isReceive,
                      accent: BurnColors.laserCyan,
                      onTap: widget.lockSectionSwitch
                          ? null
                          : () {
                              BurnHaptics.tap();
                              widget.onSectionChanged(
                                TransferHubSection.receive,
                              );
                            },
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: _HubSegmentButton(
                      key: const Key('transfer_hub_send_segment'),
                      icon: Icons.album_rounded,
                      label: 'Send',
                      selected: !isReceive,
                      accent: BurnColors.laserAmber,
                      onTap: widget.lockSectionSwitch
                          ? null
                          : () {
                              BurnHaptics.tap();
                              widget.onSectionChanged(TransferHubSection.send);
                            },
                    ),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              switchInCurve: BurnMotion.emphasizedCurve,
              switchOutCurve: BurnMotion.exitCurve,
              transitionBuilder: (child, animation) => FadeTransition(
                opacity: animation,
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: const Offset(0, 0.025),
                    end: Offset.zero,
                  ).animate(animation),
                  child: child,
                ),
              ),
              child: isReceive
                  ? KeyedSubtree(
                      key: const Key('transfer_receive_section'),
                      child: widget.receiveBody,
                    )
                  : KeyedSubtree(
                      key: const Key('transfer_send_section'),
                      child: _buildSendSection(context, pageMargin),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSendSection(BuildContext context, double pageMargin) {
    final normalizedQuery = _query.trim().toLowerCase();
    final albums = <Album>[];
    for (final section in widget.shelfSections) {
      for (final album in section.albums) {
        if (normalizedQuery.isEmpty ||
            album.title.toLowerCase().contains(normalizedQuery) ||
            album.artistName.toLowerCase().contains(normalizedQuery)) {
          albums.add(album);
        }
      }
    }

    if (widget.shelfSections.isEmpty) {
      return Center(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            pageMargin,
            BurnSpace.s300,
            pageMargin,
            BurnSpace.s400 + widget.bottomInset,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: BurnColors.cabinetSurface,
                  borderRadius: BorderRadius.circular(BurnRadius.md),
                ),
                child: const Icon(
                  Icons.album_outlined,
                  size: 32,
                  color: BurnColors.textMuted,
                ),
              ),
              const SizedBox(height: BurnSpace.s200),
              Text(
                'No albums to send yet',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: BurnSpace.s075),
              Text(
                'Import music onto your shelf to burn a copy.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (widget.onImportMusic != null) ...[
                const SizedBox(height: BurnSpace.s250),
                FilledButton.icon(
                  onPressed: widget.onImportMusic,
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Import Music'),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return ListView(
      padding: EdgeInsets.fromLTRB(
        pageMargin,
        0,
        pageMargin,
        BurnSpace.s400 + widget.bottomInset,
      ),
      children: [
        if (widget.resumableBanner != null) ...[
          widget.resumableBanner!,
          const SizedBox(height: BurnSpace.s150),
        ],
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
                  'Choose an album to arm head-to-head CD-R burning, Nearby Radar, or QR Burn Code.',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: BurnColors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: BurnSpace.s200),
        TextField(
          key: const Key('transfer_send_search'),
          controller: _searchController,
          onChanged: (value) => setState(() => _query = value),
          decoration: InputDecoration(
            hintText: 'Search albums or artists…',
            prefixIcon: const Icon(Icons.search_rounded, size: 20),
            suffixIcon: _query.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear search',
                    onPressed: () {
                      _searchController.clear();
                      setState(() => _query = '');
                    },
                    icon: const Icon(Icons.close_rounded, size: 18),
                  ),
          ),
        ),
        const SizedBox(height: BurnSpace.s200),
        if (albums.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: BurnSpace.s400),
            child: Center(
              child: Text(
                'No albums match "$_query".',
                style: const TextStyle(color: BurnColors.textMuted),
              ),
            ),
          )
        else
          for (final album in albums)
            Padding(
              padding: const EdgeInsets.only(bottom: BurnSpace.s125),
              child: Material(
                color: BurnColors.cabinetSurface,
                borderRadius: BorderRadius.circular(BurnRadius.sm),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () {
                    BurnHaptics.lockOnPulse();
                    widget.onSendAlbum(album);
                  },
                  child: Padding(
                    padding: const EdgeInsets.all(BurnSpace.s125),
                    child: Row(
                      children: [
                        JewelCaseArt(
                          albumTitle: album.title,
                          artistName: album.artistName,
                          coverFile: widget.resolveCoverFile?.call(
                            album.coverPath,
                          ),
                          isBurnedCd: false,
                          size: 52,
                          borderRadius: 6,
                        ),
                        const SizedBox(width: BurnSpace.s150),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                album.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: BurnColors.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                album.artistName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: BurnColors.textSecondary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${album.trackCount} ${album.trackCount == 1 ? 'track' : 'tracks'} · ${formatBytes(album.totalBytes)}${album.isBurnedCd ? ' · CD-R' : ''}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: BurnTextStyles.deckReadoutMuted.copyWith(
                                  fontSize: 11.5,
                                  color: BurnColors.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: BurnSpace.s125),
                        FilledButton.icon(
                          key: Key('transfer_send_album_${album.id}'),
                          style: FilledButton.styleFrom(
                            backgroundColor: BurnColors.laserAmber,
                            foregroundColor: const Color(0xFF1A1200),
                            minimumSize: const Size(0, 40),
                            padding: const EdgeInsets.symmetric(
                              horizontal: BurnSpace.s150,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                BurnRadius.pill,
                              ),
                            ),
                          ),
                          onPressed: () {
                            BurnHaptics.lockOnPulse();
                            widget.onSendAlbum(album);
                          },
                          icon: const Icon(Icons.album_rounded, size: 17),
                          label: const Text('Burn'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
      ],
    );
  }
}

class _HubSegmentButton extends StatelessWidget {
  const _HubSegmentButton({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.accent,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final Color accent;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected
          ? accent.withValues(alpha: 0.16)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(BurnRadius.pill),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: BurnMotion.emphasizedCurve,
          constraints: const BoxConstraints(minHeight: 42),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(BurnRadius.pill),
            border: Border.all(
              color: selected
                  ? accent.withValues(alpha: 0.45)
                  : Colors.transparent,
              width: 1,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 18,
                color: selected ? accent : BurnColors.textSecondary,
              ),
              const SizedBox(width: BurnSpace.s075),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: selected
                        ? BurnColors.textPrimary
                        : BurnColors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Live Riverpod-wired **Send & Receive** tab screen (`/receive`).
/// Arms Receive mode when the Receive section is active and cleanly lets the
/// user switch to Send mode to browse their library and launch `BurnSendScreen`.
class TransferHubScreen extends ConsumerStatefulWidget {
  const TransferHubScreen({
    super.key,
    this.resumeSessionId,
    this.initialSection = TransferHubSection.receive,
  });

  final String? resumeSessionId;
  final TransferHubSection initialSection;

  @override
  ConsumerState<TransferHubScreen> createState() => _TransferHubScreenState();
}

class _TransferHubScreenState extends ConsumerState<TransferHubScreen> {
  late TransferHubSection _activeSection;
  TransferState? _lastHapticState;
  int _lastHapticTrackIndex = -1;
  BurnController? _burnController;

  @override
  void initState() {
    super.initState();
    _activeSection = widget.initialSection;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _burnController = ref.read(burnControllerProvider.notifier);
      if (_activeSection == TransferHubSection.receive) {
        _armReceive();
      }
    });
  }

  @override
  void dispose() {
    final controller = _burnController;
    if (controller != null) {
      unawaited(controller.resetToIdle());
    }
    super.dispose();
  }

  void _armReceive() {
    final controller = ref.read(burnControllerProvider.notifier);
    final current = ref.read(burnControllerProvider);
    if (widget.resumeSessionId != null &&
        current.state == TransferState.pausedResumable &&
        current.sessionId == widget.resumeSessionId) {
      unawaited(controller.resumePausedTransfer());
    } else {
      unawaited(
        controller.armReceive(autoAccept: widget.resumeSessionId != null),
      );
    }
  }

  void _switchSection(TransferHubSection next) {
    if (_activeSection == next) return;
    final current = ref.read(burnControllerProvider);
    if (current.state == TransferState.burning ||
        current.state == TransferState.verifying) {
      return;
    }
    setState(() => _activeSection = next);
    final controller = ref.read(burnControllerProvider.notifier);
    if (next == TransferHubSection.receive) {
      _armReceive();
    } else if (current.state != TransferState.pausedResumable) {
      unawaited(controller.resetToIdle());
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

  File? _resolveCoverSafe(LibraryStorage storage, String? coverPath) {
    if (coverPath == null || coverPath.isEmpty) return null;
    try {
      return storage.resolveLibraryFile(coverPath);
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<BurnSessionState>(burnControllerProvider, (_, next) {
      _triggerStateHaptics(next);
    });

    final burnState = ref.watch(burnControllerProvider);
    final controller = ref.read(burnControllerProvider.notifier);
    final sections =
        ref.watch(shelfSectionsProvider).valueOrNull ?? const <ArtistShelfSection>[];
    final playback =
        ref.watch(playbackStateProvider).valueOrNull ?? const BurnPlaybackState();
    final storage = ref.watch(libraryStorageProvider);
    final bottomInset = BurnLayout.miniPlayerClearance(
      context,
      hasTrack: playback.hasTrack,
      includeFloatingNav: true,
    );
    final isLocked = burnState.state == TransferState.burning ||
        burnState.state == TransferState.verifying;

    final snapshot = burnUiSnapshotFromState(
      burnState,
      fallbackIsSending: false,
    );

    final showQrAction = _activeSection == TransferHubSection.receive &&
        (snapshot.phase == TransferState.readyToReceive ||
            snapshot.phase == TransferState.pausedResumable ||
            snapshot.phase == TransferState.idle);

    return TransferHubView(
      activeSection: _activeSection,
      onSectionChanged: _switchSection,
      lockSectionSwitch: isLocked,
      bottomInset: bottomInset,
      shelfSections: sections,
      resolveCoverFile: (coverPath) => _resolveCoverSafe(storage, coverPath),
      onOpenScanQr: showQrAction ? _openQrScanner : null,
      resumableBanner: const ShelfResumableBurnBanner(),
      onImportMusic: () => context.go(BurnRoutes.shelf),
      onSendAlbum: (album) => unawaited(context.push(BurnRoutes.burn(album.id))),
      receiveBody: BurnSessionView(
        embedded: true,
        bottomInset: bottomInset,
        snapshot: snapshot,
        onClose: () => context.go(BurnRoutes.shelf),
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
        onViewInShelf: () => context.go(BurnRoutes.shelf),
      ),
    );
  }
}
