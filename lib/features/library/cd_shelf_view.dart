import 'dart:io';

import 'package:flutter/material.dart';

import '../../../core/models/library_models.dart';
import '../../../core/models/sort_key_normalizer.dart';
import '../../../core/theme/theme.dart';
import 'widgets/album_jewel_card.dart';
import 'widgets/empty_shelf_view.dart';
import 'widgets/spine_scrubber.dart';

/// Deterministic base vertical height for each artist section on the shelf
/// (header + horizontal jewel-case album row + spacing) so A–Z spine scrubbing
/// jumps accurately in O(1) across 500+ artists. Scaled with text scale factor
/// at runtime for Dynamic Type safety.
const double kArtistShelfSectionExtent = 280.0;

/// Pure presentation view for BurnDrop's primary A–Z Artist CD Shelf
/// (`docs/PRD.md` §4 Journey B).
class CdShelfView extends StatefulWidget {
  const CdShelfView({
    super.key,
    required this.sections,
    required this.settings,
    required this.onOpenAlbum,
    required this.onQuickBurnAlbum,
    this.onAlbumLongPress,
    required this.onOpenReceive,
    required this.onOpenImport,
    required this.onOpenSettings,
    required this.onLoadSampleAlbums,
    this.resolveCoverFile,
    this.isLoadingSamples = false,
    this.isImporting = false,
    this.bottomInset = 0,
    this.resumableBanner,
    this.onOpenPlaylists,
    this.showInlineNavActions = true,
  });

  final List<ArtistShelfSection> sections;
  final AppSettings settings;
  final ValueChanged<Album> onOpenAlbum;
  final ValueChanged<Album> onQuickBurnAlbum;
  final ValueChanged<Album>? onAlbumLongPress;
  final VoidCallback onOpenReceive;
  final VoidCallback onOpenImport;
  final VoidCallback onOpenSettings;
  final VoidCallback onLoadSampleAlbums;
  final File? Function(String? coverPath)? resolveCoverFile;
  final bool isLoadingSamples;
  final bool isImporting;
  final double bottomInset;
  final Widget? resumableBanner;
  final VoidCallback? onOpenPlaylists;

  /// When `true` (default for standalone widget tests), renders Playlists &
  /// Receive directly in the AppBar. When mounted inside `_LibraryShell`
  /// (`false`), those destinations live in the adaptive NavigationBar / Rail.
  final bool showInlineNavActions;

  @override
  State<CdShelfView> createState() => _CdShelfViewState();
}

class _CdShelfViewState extends State<CdShelfView> {
  final ScrollController _scrollController = ScrollController();
  String? _activeLetter;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    if (widget.sections.isNotEmpty) {
      _activeLetter = widget.sections.first.letter;
    }
  }

  @override
  void didUpdateWidget(covariant CdShelfView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.sections.isEmpty) {
      _activeLetter = null;
    } else if (_activeLetter == null ||
        !widget.sections.any((s) => s.letter == _activeLetter)) {
      _activeLetter = widget.sections.first.letter;
    }
  }

  @override
  void dispose() {
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  double _currentSectionExtent(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 1.6);
    return kArtistShelfSectionExtent * (1.0 + (textScale - 1.0) * 0.45);
  }

  void _onScroll() {
    if (widget.sections.isEmpty || !_scrollController.hasClients) return;
    final extent = _currentSectionExtent(context);
    final index = (_scrollController.offset / extent)
        .floor()
        .clamp(0, widget.sections.length - 1);
    final letter = widget.sections[index].letter;
    if (letter != _activeLetter) {
      setState(() => _activeLetter = letter);
    }
  }

  void _jumpToLetter(String targetLetter) {
    if (widget.sections.isEmpty || !_scrollController.hasClients) return;
    final targetOrder = kSpineSections.indexOf(targetLetter);
    if (targetOrder < 0) return;

    // Find first section at or after targetLetter; fall back to last section.
    var targetIndex = widget.sections.indexWhere((section) {
      final idx = kSpineSections.indexOf(section.letter);
      return idx >= targetOrder;
    });
    if (targetIndex == -1) {
      targetIndex = widget.sections.length - 1;
    }

    final extent = _currentSectionExtent(context);
    final maxExtent = _scrollController.position.maxScrollExtent;
    final offset = (targetIndex * extent).clamp(0.0, maxExtent);
    _scrollController.jumpTo(offset);
    setState(() => _activeLetter = widget.sections[targetIndex].letter);
  }

  @override
  Widget build(BuildContext context) {
    final availableLetters = {for (final s in widget.sections) s.letter};
    final totalAlbums = widget.sections.fold<int>(
      0,
      (sum, s) => sum + s.albums.length,
    );
    final windowClass = BurnBreakpoints.of(context);
    final pageMargin = BurnBreakpoints.pageMargin(context);
    final cardSpacing =
        windowClass == WindowClass.compact ? BurnSpace.s150 : BurnSpace.s200;
    final cardWidth = windowClass == WindowClass.compact ? 144.0 : 160.0;
    final sectionExtent = _currentSectionExtent(context) +
        (windowClass == WindowClass.compact ? 0.0 : 16.0);
    final isEmpty = widget.sections.isEmpty;
    final showImportAction = widget.showInlineNavActions || !isEmpty;

    return Scaffold(
      backgroundColor: BurnColors.cabinetBg,
      appBar: AppBar(
        titleSpacing: pageMargin,
        title: Row(
          children: [
            Container(
              width: 24,
              height: 24,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                gradient: BurnGradients.cdrBadgePill,
              ),
              child: const Icon(
                Icons.album_rounded,
                size: 14,
                color: BurnColors.cabinetBg,
              ),
            ),
            const SizedBox(width: BurnSpace.s100),
            const Flexible(
              child: Text(
                'BurnDrop',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.3,
                ),
              ),
            ),
          ],
        ),
        actions: [
          if (widget.showInlineNavActions)
            TextButton.icon(
              key: const Key('shelf_receive_cd_btn'),
              style: TextButton.styleFrom(
                backgroundColor: BurnColors.laserCyan.withValues(alpha: 0.10),
                foregroundColor: BurnColors.laserCyan,
                minimumSize: const Size(BurnTouch.minTarget, BurnTouch.minTarget),
                padding: const EdgeInsets.symmetric(
                  horizontal: BurnSpace.s150,
                  vertical: BurnSpace.s100,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(BurnRadius.pill),
                  side: BorderSide(
                    color: BurnColors.laserCyan.withValues(alpha: 0.28),
                  ),
                ),
              ),
              onPressed: () {
                BurnHaptics.tap();
                widget.onOpenReceive();
              },
              icon: const Icon(Icons.wifi_tethering_rounded, size: 16),
              label: const Text(
                'Receive',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
          if (showImportAction)
            IconButton(
              key: const Key('shelf_import_btn'),
              tooltip: 'Import, Custom Album, or Splicer',
              constraints: const BoxConstraints(
                minWidth: BurnTouch.minTarget,
                minHeight: BurnTouch.minTarget,
              ),
              onPressed: () {
                BurnHaptics.tap();
                widget.onOpenImport();
              },
              icon: const Icon(Icons.add_rounded, size: 24),
            ),
          if (widget.showInlineNavActions && widget.onOpenPlaylists != null)
            IconButton(
              key: const Key('shelf_playlists_btn'),
              tooltip: 'Playlists',
              constraints: const BoxConstraints(
                minWidth: BurnTouch.minTarget,
                minHeight: BurnTouch.minTarget,
              ),
              onPressed: () {
                BurnHaptics.tap();
                widget.onOpenPlaylists!();
              },
              icon: const Icon(Icons.queue_music_rounded, size: 22),
            ),
          IconButton(
            key: const Key('shelf_settings_btn'),
            tooltip: 'Settings',
            constraints: const BoxConstraints(
              minWidth: BurnTouch.minTarget,
              minHeight: BurnTouch.minTarget,
            ),
            onPressed: () {
              BurnHaptics.tap();
              widget.onOpenSettings();
            },
            icon: const Icon(Icons.tune_rounded, size: 22),
          ),
          const SizedBox(width: BurnSpace.s050),
        ],
      ),
      body: Column(
        children: [
          // Quiet metadata & sort strip (flush trailing sort label)
          if (!isEmpty)
            Padding(
              padding: EdgeInsets.fromLTRB(
                pageMargin,
                BurnSpace.s100,
                pageMargin,
                BurnSpace.s100,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      '${widget.sections.length} ${widget.sections.length == 1 ? 'ARTIST' : 'ARTISTS'} · $totalAlbums ${totalAlbums == 1 ? 'ALBUM' : 'ALBUMS'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: BurnColors.textMuted,
                            fontWeight: FontWeight.w500,
                          ),
                    ),
                  ),
                  const SizedBox(width: BurnSpace.s100),
                  Text(
                    widget.settings.ignoreLeadingThe
                        ? 'A–Z (IGNORE "THE")'
                        : 'A–Z (LITERAL)',
                    key: const Key('shelf_sort_mode_label'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: BurnColors.laserAmber,
                        ),
                  ),
                ],
              ),
            ),
          if (widget.resumableBanner != null) widget.resumableBanner!,
          Expanded(
            child: isEmpty
                ? EmptyShelfView(
                    isLoadingSamples: widget.isLoadingSamples,
                    isImporting: widget.isImporting,
                    onLoadSampleAlbums: widget.onLoadSampleAlbums,
                    onImportMusic: widget.onOpenImport,
                    onReceiveCd: widget.onOpenReceive,
                  )
                : Stack(
                    children: [
                      ListView.builder(
                        key: const Key('az_cd_shelf_list'),
                        controller: _scrollController,
                        itemCount: widget.sections.length,
                        itemExtent: sectionExtent,
                        padding: EdgeInsets.only(
                          bottom: BurnSpace.s300 + widget.bottomInset,
                        ),
                        itemBuilder: (context, index) {
                          final section = widget.sections[index];
                          final showLetterBadge = index == 0 ||
                              widget.sections[index - 1].letter !=
                                  section.letter;
                          return _ArtistShelfRow(
                            section: section,
                            showLetterBadge: showLetterBadge,
                            pageMargin: pageMargin,
                            cardSpacing: cardSpacing,
                            cardWidth: cardWidth,
                            resolveCoverFile: widget.resolveCoverFile,
                            onOpenAlbum: widget.onOpenAlbum,
                            onQuickBurnAlbum: widget.onQuickBurnAlbum,
                            onAlbumLongPress: widget.onAlbumLongPress,
                          );
                        },
                      ),
                      Positioned(
                        top: BurnSpace.s100,
                        bottom: BurnSpace.s200 + widget.bottomInset,
                        right: BurnSpace.s050,
                        child: SpineScrubber(
                          availableLetters: availableLetters,
                          activeLetter: _activeLetter,
                          onLetterSelected: _jumpToLetter,
                        ),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

class _ArtistShelfRow extends StatelessWidget {
  const _ArtistShelfRow({
    required this.section,
    required this.showLetterBadge,
    required this.pageMargin,
    required this.cardSpacing,
    required this.cardWidth,
    required this.onOpenAlbum,
    required this.onQuickBurnAlbum,
    this.onAlbumLongPress,
    this.resolveCoverFile,
  });

  final ArtistShelfSection section;
  final bool showLetterBadge;
  final double pageMargin;
  final double cardSpacing;
  final double cardWidth;
  final ValueChanged<Album> onOpenAlbum;
  final ValueChanged<Album> onQuickBurnAlbum;
  final ValueChanged<Album>? onAlbumLongPress;
  final File? Function(String? coverPath)? resolveCoverFile;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ArtistSectionHeader(
          artist: section.artist,
          showLetterBadge: showLetterBadge,
          horizontalStart: pageMargin,
        ),
        Expanded(
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.only(left: pageMargin, right: 52),
            itemCount: section.albums.length,
            separatorBuilder: (_, _) => SizedBox(width: cardSpacing),
            itemBuilder: (context, albumIndex) {
              final album = section.albums[albumIndex];
              return AlbumJewelCard(
                album: album,
                width: cardWidth,
                coverFile: resolveCoverFile?.call(album.coverPath),
                onTap: () => onOpenAlbum(album),
                onLongPress: () => (onAlbumLongPress ?? onQuickBurnAlbum)(album),
              );
            },
          ),
        ),
      ],
    );
  }
}
