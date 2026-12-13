import 'dart:io';

import 'package:flutter/material.dart';

import '../../../core/models/library_models.dart';
import '../../../core/models/sort_key_normalizer.dart';
import '../../../core/theme/theme.dart';
import 'widgets/album_jewel_card.dart';
import 'widgets/empty_shelf_view.dart';
import 'widgets/spine_scrubber.dart';

/// Deterministic vertical height for each artist section on the shelf
/// (header + horizontal jewel-case album row + subtle shelf rail) so A–Z spine
/// scrubbing jumps accurately in O(1) across 500+ artists.
const double kArtistShelfSectionExtent = 286.0;

/// Pure presentation view for BurnDrop's primary A–Z Artist CD Shelf
/// (`docs/PRD.md` §4 Journey B).
class CdShelfView extends StatefulWidget {
  const CdShelfView({
    super.key,
    required this.sections,
    required this.settings,
    required this.onOpenAlbum,
    required this.onQuickBurnAlbum,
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
  });

  final List<ArtistShelfSection> sections;
  final AppSettings settings;
  final ValueChanged<Album> onOpenAlbum;
  final ValueChanged<Album> onQuickBurnAlbum;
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

  void _onScroll() {
    if (widget.sections.isEmpty || !_scrollController.hasClients) return;
    final index = (_scrollController.offset / kArtistShelfSectionExtent)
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

    final maxExtent = _scrollController.position.maxScrollExtent;
    final offset = (targetIndex * kArtistShelfSectionExtent).clamp(0.0, maxExtent);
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

    return Scaffold(
      backgroundColor: BurnColors.cabinetBg,
      appBar: AppBar(
        titleSpacing: 14,
        title: Row(
          children: [
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: BurnGradients.cdrBadgePill,
                boxShadow: [
                  BoxShadow(
                    color: BurnColors.laserCyan.withValues(alpha: 0.25),
                    blurRadius: 10,
                  ),
                ],
              ),
              child: const Icon(
                Icons.album_rounded,
                size: 17,
                color: Color(0xFF10131A),
              ),
            ),
            const SizedBox(width: 8),
            const Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'BurnDrop',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                      letterSpacing: -0.4,
                    ),
                  ),
                  Text(
                    'CD SHELF',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.2,
                      color: BurnColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 2),
            child: TextButton.icon(
              key: const Key('shelf_receive_cd_btn'),
              style: TextButton.styleFrom(
                backgroundColor: BurnColors.laserCyanDim,
                foregroundColor: BurnColors.laserCyan,
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                minimumSize: const Size(0, 34),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: BorderSide(
                    color: BurnColors.laserCyan.withValues(alpha: 0.35),
                  ),
                ),
              ),
              onPressed: () {
                BurnHaptics.tap();
                widget.onOpenReceive();
              },
              icon: const Icon(Icons.wifi_tethering_rounded, size: 16),
              label: const Text(
                'Receive CD',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
              ),
            ),
          ),
          IconButton(
            key: const Key('shelf_import_btn'),
            tooltip: 'Import, Custom Album, or Splicer',
            visualDensity: VisualDensity.compact,
            onPressed: () {
              BurnHaptics.tap();
              widget.onOpenImport();
            },
            icon: const Icon(Icons.add_circle_outline_rounded),
          ),
          if (widget.onOpenPlaylists != null)
            IconButton(
              key: const Key('shelf_playlists_btn'),
              tooltip: 'Playlists',
              visualDensity: VisualDensity.compact,
              onPressed: () {
                BurnHaptics.tap();
                widget.onOpenPlaylists!();
              },
              icon: const Icon(Icons.queue_music_rounded),
            ),
          IconButton(
            key: const Key('shelf_settings_btn'),
            tooltip: 'Settings',
            visualDensity: VisualDensity.compact,
            onPressed: () {
              BurnHaptics.tap();
              widget.onOpenSettings();
            },
            icon: const Icon(Icons.tune_rounded),
          ),
          const SizedBox(width: 2),
        ],
      ),
      body: Column(
        children: [
          // Subtle stereo-cabinet status rail
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
            decoration: const BoxDecoration(
              color: BurnColors.cabinetSurface,
              border: Border(
                top: BorderSide(color: BurnColors.cabinetHairline),
                bottom: BorderSide(color: BurnColors.cabinetHairline),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    widget.sections.isEmpty
                        ? 'NO ALBUMS ON RACK'
                        : '${widget.sections.length} ${widget.sections.length == 1 ? 'ARTIST' : 'ARTISTS'} • $totalAlbums ${totalAlbums == 1 ? 'CD' : 'CDS'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: BurnTextStyles.rackLabel.copyWith(
                      fontSize: 10.5,
                      letterSpacing: 1.1,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    widget.settings.ignoreLeadingThe
                        ? 'A–Z (IGNORE "THE")'
                        : 'A–Z (LITERAL)',
                    key: const Key('shelf_sort_mode_label'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: BurnTextStyles.rackLabel.copyWith(
                      fontSize: 10,
                      letterSpacing: 0.9,
                      color: BurnColors.laserAmber,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (widget.resumableBanner != null) widget.resumableBanner!,
          Expanded(
            child: widget.sections.isEmpty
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
                        itemExtent: kArtistShelfSectionExtent,
                        padding: EdgeInsets.only(
                          bottom: 24 + widget.bottomInset,
                        ),
                        itemBuilder: (context, index) {
                          final section = widget.sections[index];
                          final showLetterBadge = index == 0 ||
                              widget.sections[index - 1].letter != section.letter;
                          return _ArtistShelfRow(
                            section: section,
                            showLetterBadge: showLetterBadge,
                            resolveCoverFile: widget.resolveCoverFile,
                            onOpenAlbum: widget.onOpenAlbum,
                            onQuickBurnAlbum: widget.onQuickBurnAlbum,
                          );
                        },
                      ),
                      Positioned(
                        top: 10,
                        bottom: 14 + widget.bottomInset,
                        right: 6,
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
    required this.onOpenAlbum,
    required this.onQuickBurnAlbum,
    this.resolveCoverFile,
  });

  final ArtistShelfSection section;
  final bool showLetterBadge;
  final ValueChanged<Album> onOpenAlbum;
  final ValueChanged<Album> onQuickBurnAlbum;
  final File? Function(String? coverPath)? resolveCoverFile;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ArtistSectionHeader(
          artist: section.artist,
          showLetterBadge: showLetterBadge,
        ),
        Expanded(
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.only(left: 16, right: 48),
            itemCount: section.albums.length,
            separatorBuilder: (_, _) => const SizedBox(width: 14),
            itemBuilder: (context, albumIndex) {
              final album = section.albums[albumIndex];
              return AlbumJewelCard(
                album: album,
                coverFile: resolveCoverFile?.call(album.coverPath),
                onTap: () => onOpenAlbum(album),
                onLongPress: () => onQuickBurnAlbum(album),
              );
            },
          ),
        ),
        // Subtle physical shelf rail divider
        Container(
          height: 3,
          margin: const EdgeInsets.only(left: 16, right: 42, top: 2),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(2),
            gradient: const LinearGradient(
              colors: [
                Color(0xFF282834),
                Color(0xFF1A1A22),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
