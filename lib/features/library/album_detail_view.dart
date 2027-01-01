import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/models/library_models.dart';
import '../../../core/theme/theme.dart';

/// Album Detail screen displaying the full unobstructed album cover edge-to-edge
/// above the album title, with the cover-derived color gradient fading out from
/// directly under the artwork through the metadata, action buttons, and tracklist.
class AlbumDetailView extends StatefulWidget {
  const AlbumDetailView({
    super.key,
    required this.detail,
    required this.onBurnCopy,
    required this.onPlayTrack,
    required this.onDeleteAlbum,
    this.coverFile,
    this.activeTrackId,
    this.isPlaying = false,
    this.bottomInset = 0,
    this.onEditAlbum,
    this.onEditTrack,
    this.onAddTrackToPlaylist,
    this.onDeleteTrack,
    this.onReorderTracks,
    this.lyricsDownloadedCount = 0,
    this.isDownloadingLyrics = false,
    this.lyricsProgressLabel,
    this.onDownloadAlbumLyrics,
    this.enableHero = true,
  });

  final AlbumDetail detail;
  final VoidCallback onBurnCopy;
  final ValueChanged<int> onPlayTrack;
  final VoidCallback onDeleteAlbum;
  final File? coverFile;
  final String? activeTrackId;
  final bool isPlaying;
  final double bottomInset;
  final VoidCallback? onEditAlbum;
  final ValueChanged<Track>? onEditTrack;
  final ValueChanged<Track>? onAddTrackToPlaylist;
  final ValueChanged<Track>? onDeleteTrack;
  final Future<void> Function(List<String> orderedTrackIds)? onReorderTracks;
  final int lyricsDownloadedCount;
  final bool isDownloadingLyrics;
  final String? lyricsProgressLabel;
  final VoidCallback? onDownloadAlbumLyrics;
  final bool enableHero;

  @override
  State<AlbumDetailView> createState() => _AlbumDetailViewState();
}

class _AlbumDetailViewState extends State<AlbumDetailView> {
  late AlbumVisualPalette _palette;
  int _paletteEpoch = 0;

  @override
  void initState() {
    super.initState();
    _palette = AlbumVisualPalette.fromMetadata(
      widget.detail.album.title,
      widget.detail.album.artistName,
    );
    _loadPaletteFromCover();
  }

  @override
  void didUpdateWidget(covariant AlbumDetailView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final albumChanged =
        oldWidget.detail.album.id != widget.detail.album.id ||
            oldWidget.detail.album.title != widget.detail.album.title ||
            oldWidget.detail.album.artistName !=
                widget.detail.album.artistName;
    final coverChanged = oldWidget.coverFile?.path != widget.coverFile?.path;
    if (albumChanged || coverChanged) {
      if (albumChanged) {
        _palette = AlbumVisualPalette.fromMetadata(
          widget.detail.album.title,
          widget.detail.album.artistName,
        );
      }
      _loadPaletteFromCover();
    }
  }

  void _loadPaletteFromCover() {
    final file = widget.coverFile;
    if (file == null) return;
    final epoch = ++_paletteEpoch;
    AlbumVisualPalette.extractFromFile(file).then((extracted) {
      if (!mounted || epoch != _paletteEpoch || extracted == null) return;
      setState(() => _palette = extracted);
    });
  }

  @override
  Widget build(BuildContext context) {
    final detail = widget.detail;
    final album = detail.album;
    final tracks = detail.tracks;
    final totalDuration = Duration(milliseconds: detail.totalDurationMs);
    final hasMultiDisc = tracks.map((t) => t.discNumber).toSet().length > 1;
    final palette = _palette;
    final size = MediaQuery.sizeOf(context);
    final isShortViewport = size.height < 680;
    final coverHeight = isShortViewport
        ? math.min(size.width, size.height * 0.46).clamp(220.0, 320.0)
        : size.width.clamp(320.0, 440.0);
    final coverRatio = (coverHeight / size.height).clamp(0.25, 0.65);
    final underCoverColor = Color.lerp(palette.coverTop, palette.base, 0.45)!;

    final metaParts = <String>[
      if (album.releaseYear != null) '${album.releaseYear}',
      '${tracks.length} ${tracks.length == 1 ? 'track' : 'tracks'}',
      if (detail.totalDurationMs > 0) formatDuration(totalDuration),
      formatBytes(album.totalBytes),
    ];

    return Scaffold(
      backgroundColor: palette.deep,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Continuous album-derived gradient fading out from under the cover
          Positioned.fill(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 280),
              curve: Curves.easeOutCubic,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    underCoverColor,
                    underCoverColor,
                    palette.base,
                    palette.deep,
                  ],
                  stops: [
                    0.0,
                    coverRatio,
                    (coverRatio + 0.18).clamp(0.0, 0.92),
                    1.0,
                  ],
                ),
              ),
            ),
          ),
          CustomScrollView(
            slivers: [
              // Full unobstructed edge-to-edge album cover above metadata
              SliverToBoxAdapter(
                child: SizedBox(
                  height: coverHeight,
                  width: double.infinity,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      KeyedSubtree(
                        key: const Key('album_detail_jewel_case'),
                        child: widget.enableHero
                            ? Hero(
                                tag: albumCoverHeroTag(album.id),
                                createRectTween: burnCoverRectTween,
                                flightShuttleBuilder:
                                    buildAlbumCoverFlightShuttle(
                                  albumTitle: album.title,
                                  artistName: album.artistName,
                                  coverFile: widget.coverFile,
                                  palette: palette,
                                ),
                                child: FullBleedAlbumArtwork(
                                  albumTitle: album.title,
                                  artistName: album.artistName,
                                  coverFile: widget.coverFile,
                                  palette: palette,
                                ),
                              )
                            : FullBleedAlbumArtwork(
                                albumTitle: album.title,
                                artistName: album.artistName,
                                coverFile: widget.coverFile,
                                palette: palette,
                              ),
                      ),
                      // Subtle top vignette so floating action icons read clearly
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        height: 96,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.black.withValues(alpha: 0.36),
                                Colors.transparent,
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              // Album identity placed cleanly below the full cover over the fade
              SliverToBoxAdapter(
                child: _RouteContentReveal(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      BurnSpace.s250,
                      BurnSpace.s250,
                      BurnSpace.s250,
                      BurnSpace.s0,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (album.isBurnedCd || album.isCustom) ...[
                          _AlbumTagPill(
                            label: album.isBurnedCd
                                ? 'BURNED CD-R'
                                : 'CUSTOM ALBUM',
                            color: album.isBurnedCd
                                ? BurnColors.laserCyan
                                : palette.accent,
                          ),
                          const SizedBox(height: BurnSpace.s100),
                        ],
                        Text(
                          album.title,
                          key: const Key('album_detail_title'),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.headlineMedium,
                        ),
                        const SizedBox(height: BurnSpace.s050),
                        Text(
                          album.artistName,
                          key: const Key('album_detail_artist'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                            color: Colors.white.withValues(alpha: 0.86),
                          ),
                        ),
                        const SizedBox(height: BurnSpace.s075),
                        Text(
                          metaParts.join(' · '),
                          style: BurnTextStyles.deckReadoutMuted.copyWith(
                            fontSize: 12,
                            color: Colors.white.withValues(alpha: 0.62),
                          ),
                        ),
                        if (album.isBurnedCd) ...[
                          const SizedBox(height: BurnSpace.s150),
                          CdrProvenanceBadge(
                            key: const Key('album_detail_provenance'),
                            burnedFromName: album.burnedFromName,
                            burnedAt: album.burnedAt,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              // Seamless cover-tinted action buttons sitting directly on palette.base
              SliverToBoxAdapter(
                child: _RouteContentReveal(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      BurnSpace.s250,
                      BurnSpace.s200,
                      BurnSpace.s250,
                      BurnSpace.s300,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          flex: 6,
                          child: FilledButton.icon(
                            key: const Key('album_detail_play_btn'),
                            style: FilledButton.styleFrom(
                              backgroundColor: palette.accent,
                              foregroundColor: palette.onAccent,
                              elevation: 0,
                              minimumSize: const Size(
                                BurnTouch.minTarget,
                                BurnTouch.minTarget,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius:
                                    BorderRadius.circular(BurnRadius.sm),
                              ),
                            ),
                            onPressed: tracks.isEmpty
                                ? null
                                : () {
                                    BurnHaptics.tap();
                                    widget.onPlayTrack(0);
                                  },
                            icon:
                                const Icon(Icons.play_arrow_rounded, size: 22),
                            label: const Text('Play Album'),
                          ),
                        ),
                        if (widget.onDownloadAlbumLyrics != null) ...[
                          const SizedBox(width: BurnSpace.s150),
                          Expanded(
                            flex: 5,
                            child: FilledButton.icon(
                              key: const Key('album_detail_lyrics_btn'),
                              style: FilledButton.styleFrom(
                                backgroundColor:
                                    Colors.white.withValues(alpha: 0.12),
                                foregroundColor: BurnColors.textPrimary,
                                disabledBackgroundColor:
                                    Colors.white.withValues(alpha: 0.05),
                                elevation: 0,
                                minimumSize: const Size(
                                  BurnTouch.minTarget,
                                  BurnTouch.minTarget,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius:
                                      BorderRadius.circular(BurnRadius.sm),
                                  side: BorderSide(
                                    color: Colors.white.withValues(alpha: 0.14),
                                  ),
                                ),
                              ),
                              onPressed: tracks.isEmpty ||
                                      widget.isDownloadingLyrics
                                  ? null
                                  : () {
                                      BurnHaptics.tap();
                                      widget.onDownloadAlbumLyrics!();
                                    },
                              icon: widget.isDownloadingLyrics
                                  ? SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: palette.accent,
                                      ),
                                    )
                                  : const Icon(Icons.lyrics_outlined, size: 18),
                              label: Text(
                                widget.isDownloadingLyrics
                                    ? (widget.lyricsProgressLabel ??
                                        'Downloading…')
                                    : (widget.lyricsDownloadedCount > 0
                                        ? 'Lyrics · ${widget.lyricsDownloadedCount}/${tracks.length}'
                                        : 'Download Lyrics'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              // Seamless tracklist header directly on the faded cover color
              SliverToBoxAdapter(
                child: _RouteContentReveal(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      BurnSpace.s250,
                      BurnSpace.s0,
                      BurnSpace.s250,
                      BurnSpace.s100,
                    ),
                    child: Row(
                      children: [
                        Text(
                          'TRACKLIST',
                          style:
                              Theme.of(context).textTheme.labelSmall?.copyWith(
                                    color: Colors.white.withValues(alpha: 0.56),
                                  ),
                        ),
                        const Spacer(),
                        Text(
                          'DURATION',
                          style:
                              Theme.of(context).textTheme.labelSmall?.copyWith(
                                    color: Colors.white.withValues(alpha: 0.56),
                                  ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              // Clean divider-free tracklist with rounded active-track wash
              SliverPadding(
                padding: EdgeInsets.only(
                  bottom: BurnSpace.s400 + widget.bottomInset,
                ),
                sliver: SliverList.builder(
                  itemCount: tracks.length,
                  itemBuilder: (context, index) {
                    final track = tracks[index];
                    final showDiscBanner = hasMultiDisc &&
                        (index == 0 ||
                            tracks[index - 1].discNumber != track.discNumber);
                    final isActive = track.id == widget.activeTrackId;
                    final codecBadge = _codecTag(track.mimeType);

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (showDiscBanner)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                              BurnSpace.s250,
                              BurnSpace.s200,
                              BurnSpace.s250,
                              BurnSpace.s050,
                            ),
                            child: Text(
                              'DISC ${track.discNumber}',
                              style: BurnTextStyles.rackLabel.copyWith(
                                color: palette.accent,
                              ),
                            ),
                          ),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: BurnSpace.s150,
                            vertical: BurnSpace.s025,
                          ),
                          child: Material(
                            color: isActive
                                ? palette.accent.withValues(alpha: 0.12)
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(BurnRadius.sm),
                            clipBehavior: Clip.antiAlias,
                            child: ListTile(
                              key: Key('album_track_$index'),
                              minVerticalPadding: BurnSpace.s100,
                              shape: RoundedRectangleBorder(
                                borderRadius:
                                    BorderRadius.circular(BurnRadius.sm),
                              ),
                              contentPadding: const EdgeInsets.only(
                                left: BurnSpace.s150,
                                right: BurnSpace.s050,
                              ),
                              leading: SizedBox(
                                width: 28,
                                child: Center(
                                  child: AnimatedSwitcher(
                                    duration: const Duration(milliseconds: 200),
                                    switchInCurve: BurnMotion.emphasizedCurve,
                                    switchOutCurve: BurnMotion.exitCurve,
                                    transitionBuilder: (child, anim) =>
                                        FadeTransition(
                                      opacity: anim,
                                      child: ScaleTransition(
                                        scale: Tween<double>(
                                          begin: 0.8,
                                          end: 1.0,
                                        ).animate(anim),
                                        child: child,
                                      ),
                                    ),
                                    child: isActive
                                        ? Icon(
                                            widget.isPlaying
                                                ? Icons.graphic_eq_rounded
                                                : Icons
                                                    .pause_circle_outline_rounded,
                                            key: ValueKey(
                                              'active_${widget.isPlaying}',
                                            ),
                                            color: palette.accent,
                                            size: 20,
                                          )
                                        : Text(
                                            track.trackNumber
                                                .toString()
                                                .padLeft(2, '0'),
                                            key: ValueKey(
                                              'num_${track.trackNumber}',
                                            ),
                                            style: BurnTextStyles
                                                .deckReadoutMuted
                                                .copyWith(
                                              color: Colors.white
                                                  .withValues(alpha: 0.56),
                                            ),
                                          ),
                                  ),
                                ),
                              ),
                              title: Text(
                                track.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: isActive
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: isActive
                                      ? palette.accent
                                      : BurnColors.textPrimary,
                                ),
                              ),
                              subtitle: Text(
                                '$codecBadge · ${formatBytes(track.fileSizeBytes)}',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Colors.white.withValues(alpha: 0.54),
                                ),
                              ),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    formatDuration(track.duration),
                                    style: BurnTextStyles.deckReadoutMuted
                                        .copyWith(
                                      color:
                                          Colors.white.withValues(alpha: 0.62),
                                    ),
                                  ),
                                  if (widget.onEditTrack != null ||
                                      widget.onAddTrackToPlaylist != null ||
                                      widget.onDeleteTrack != null)
                                    PopupMenuButton<String>(
                                      key: Key('album_track_menu_$index'),
                                      icon: Icon(
                                        Icons.more_vert_rounded,
                                        size: 20,
                                        color: Colors.white
                                            .withValues(alpha: 0.62),
                                      ),
                                      color: BurnColors.cabinetElevated,
                                      onSelected: (choice) {
                                        if (choice == 'edit' &&
                                            widget.onEditTrack != null) {
                                          widget.onEditTrack!(track);
                                        } else if (choice == 'playlist' &&
                                            widget.onAddTrackToPlaylist !=
                                                null) {
                                          widget.onAddTrackToPlaylist!(track);
                                        } else if (choice == 'delete' &&
                                            widget.onDeleteTrack != null) {
                                          widget.onDeleteTrack!(track);
                                        }
                                      },
                                      itemBuilder: (_) => [
                                        if (widget.onEditTrack != null)
                                          const PopupMenuItem(
                                            value: 'edit',
                                            child:
                                                Text('Edit Track & Filename'),
                                          ),
                                        if (widget.onAddTrackToPlaylist != null)
                                          const PopupMenuItem(
                                            value: 'playlist',
                                            child: Text('Add to Playlist'),
                                          ),
                                        if (widget.onDeleteTrack != null)
                                          const PopupMenuItem(
                                            value: 'delete',
                                            child: Text(
                                              'Delete Track',
                                              style: TextStyle(
                                                color: BurnColors.statusError,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                ],
                              ),
                              onTap: () {
                                BurnHaptics.tap();
                                widget.onPlayTrack(index);
                              },
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
          // Floating translucent top controls layered cleanly over full-bleed cover
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: Row(
                  children: [
                    if (Navigator.of(context).canPop())
                      _FloatingCircleButton(
                        tooltip: 'Back',
                        icon: Icons.arrow_back_rounded,
                        onPressed: () => Navigator.of(context).maybePop(),
                      ),
                    const Spacer(),
                    if (widget.onEditAlbum != null) ...[
                      _FloatingCircleButton(
                        key: const Key('album_detail_edit_btn'),
                        tooltip: 'Edit Album Metadata',
                        icon: Icons.edit_outlined,
                        onPressed: () {
                          BurnHaptics.tap();
                          widget.onEditAlbum!();
                        },
                      ),
                      const SizedBox(width: 8),
                    ],
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.36),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.10),
                        ),
                      ),
                      child: PopupMenuButton<String>(
                        key: const Key('album_detail_menu'),
                        constraints: const BoxConstraints(
                          minWidth: BurnTouch.minTarget,
                          minHeight: BurnTouch.minTarget,
                        ),
                        icon: const Icon(
                          Icons.more_vert_rounded,
                          color: BurnColors.textPrimary,
                          size: 20,
                        ),
                        color: BurnColors.cabinetElevated,
                        onSelected: (choice) {
                          if (choice == 'burn') {
                            BurnHaptics.lockOnPulse();
                            widget.onBurnCopy();
                          } else if (choice == 'edit' &&
                              widget.onEditAlbum != null) {
                            widget.onEditAlbum!();
                          } else if (choice == 'reorder' &&
                              widget.onReorderTracks != null) {
                            _openReorderDialog(context, tracks);
                          } else if (choice == 'delete') {
                            _confirmDelete(context, album);
                          }
                        },
                        itemBuilder: (_) => [
                          const PopupMenuItem<String>(
                            key: Key('album_detail_menu_burn'),
                            value: 'burn',
                            child: Row(
                              children: [
                                Icon(
                                  Icons.album_rounded,
                                  color: BurnColors.laserAmber,
                                  size: 20,
                                ),
                                SizedBox(width: 10),
                                Flexible(
                                  child: Text(
                                    'Burn / Send Copy',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (widget.onEditAlbum != null)
                            const PopupMenuItem<String>(
                              value: 'edit',
                              child: Row(
                                children: [
                                  Icon(Icons.edit_outlined, size: 20),
                                  SizedBox(width: 10),
                                  Flexible(
                                    child: Text(
                                      'Edit Album Metadata',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          if (widget.onReorderTracks != null &&
                              tracks.length > 1)
                            const PopupMenuItem<String>(
                              value: 'reorder',
                              child: Row(
                                children: [
                                  Icon(Icons.reorder_rounded, size: 20),
                                  SizedBox(width: 10),
                                  Flexible(
                                    child: Text(
                                      'Reorder Tracks',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          const PopupMenuItem<String>(
                            value: 'delete',
                            child: Row(
                              children: [
                                Icon(Icons.delete_outline_rounded,
                                    color: BurnColors.statusError, size: 20),
                                SizedBox(width: 10),
                                Flexible(
                                  child: Text(
                                    'Delete Album',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: BurnColors.statusError,
                                    ),
                                  ),
                                ),
                              ],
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

  String _codecTag(String mimeType) {
    final lower = mimeType.toLowerCase();
    if (lower.contains('flac')) return 'FLAC';
    if (lower.contains('wav')) return 'WAV';
    if (lower.contains('aiff')) return 'AIFF';
    if (lower.contains('mpeg') || lower.contains('mp3')) return 'MP3';
    if (lower.contains('mp4') || lower.contains('m4a')) return 'M4A';
    if (lower.contains('aac')) return 'AAC';
    if (lower.contains('ogg')) return 'OGG';
    if (lower.contains('opus')) return 'OPUS';
    return 'AUDIO';
  }

  Future<void> _confirmDelete(BuildContext context, Album album) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove Album?'),
        content: Text(
          'Delete "${album.title}" by ${album.artistName} and its local audio files from BurnDrop? This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: BurnColors.statusError,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      widget.onDeleteAlbum();
    }
  }

  Future<void> _openReorderDialog(
    BuildContext context,
    List<Track> tracks,
  ) async {
    final mutable = List<Track>.from(tracks);
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Reorder Tracks'),
          content: SizedBox(
            width: double.maxFinite,
            height: 320,
            child: ReorderableListView.builder(
              itemCount: mutable.length,
              onReorderItem: (oldIndex, newIndex) {
                setDialogState(() {
                  final item = mutable.removeAt(oldIndex);
                  mutable.insert(newIndex, item);
                });
              },
              itemBuilder: (_, idx) => ListTile(
                key: ValueKey(mutable[idx].id),
                leading: Text('${idx + 1}'.padLeft(2, '0')),
                title: Text(
                  mutable[idx].title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Save Order'),
            ),
          ],
        ),
      ),
    );
    if (saved == true && widget.onReorderTracks != null) {
      await widget.onReorderTracks!(mutable.map((t) => t.id).toList());
    }
  }
}

class _RouteContentReveal extends StatelessWidget {
  const _RouteContentReveal({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    final routeAnimation = ModalRoute.of(context)?.animation;
    if (routeAnimation == null || routeAnimation.isCompleted) return child;
    final curved = CurvedAnimation(
      parent: routeAnimation,
      curve: const Interval(0.24, 1.0, curve: BurnMotion.emphasizedCurve),
      reverseCurve: const Interval(0.0, 0.5, curve: BurnMotion.exitCurve),
    );
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.045),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      ),
    );
  }
}

class _AlbumTagPill extends StatelessWidget {
  const _AlbumTagPill({
    required this.label,
    required this.color,
  });

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(
          color: color.withValues(alpha: 0.45),
          width: 0.8,
        ),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.9,
          color: color,
        ),
      ),
    );
  }
}

class _FloatingCircleButton extends StatelessWidget {
  const _FloatingCircleButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.36),
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
      ),
      child: IconButton(
        tooltip: tooltip,
        constraints: const BoxConstraints(
          minWidth: BurnTouch.minTarget,
          minHeight: BurnTouch.minTarget,
        ),
        onPressed: onPressed,
        icon: Icon(icon, size: 20, color: BurnColors.textPrimary),
      ),
    );
  }
}
