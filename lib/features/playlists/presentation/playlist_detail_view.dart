import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/models/models.dart';
import '../../../core/theme/theme.dart';
import '../../player/domain/playback_state.dart';
import 'playlist_track_picker_sheet.dart';

/// Detail view for a cross-album [Playlist], with full-bleed cover artwork
/// fading seamlessly into an extracted [AlbumVisualPalette] across its hero
/// controls and divider-free reorderable tracklist.
class PlaylistDetailView extends ConsumerStatefulWidget {
  const PlaylistDetailView({
    super.key,
    required this.playlistId,
  });

  final String playlistId;

  @override
  ConsumerState<PlaylistDetailView> createState() => _PlaylistDetailViewState();
}

class _PlaylistDetailViewState extends ConsumerState<PlaylistDetailView> {
  AlbumVisualPalette? _extractedPalette;
  String? _loadedCoverPath;
  int _paletteEpoch = 0;

  void _syncCoverPalette(File? coverFile) {
    final path = coverFile?.path;
    if (path == _loadedCoverPath) return;
    _loadedCoverPath = path;
    if (coverFile == null) {
      _extractedPalette = null;
      return;
    }
    final epoch = ++_paletteEpoch;
    AlbumVisualPalette.extractFromFile(coverFile).then((extracted) {
      if (!mounted || epoch != _paletteEpoch || extracted == null) return;
      setState(() => _extractedPalette = extracted);
    });
  }

  Future<void> _openTrackPicker(BuildContext context) async {
    final libraryRepo = ref.read(libraryRepositoryProvider);
    final albums = await libraryRepo.listAllAlbumDetails();
    if (!context.mounted) return;

    final selectedTrackIds = await showModalBottomSheet<List<String>>(
      context: context,
      isScrollControlled: true,
      builder: (_) => PlaylistTrackPickerSheet(albums: albums),
    );
    if (selectedTrackIds != null && selectedTrackIds.isNotEmpty) {
      await ref
          .read(playlistRepositoryProvider)
          .addTracksToPlaylist(widget.playlistId, selectedTrackIds);
    }
  }

  @override
  Widget build(BuildContext context) {
    final detailAsync = ref.watch(playlistDetailProvider(widget.playlistId));
    final playback =
        ref.watch(playbackStateProvider).valueOrNull ?? const BurnPlaybackState();
    final controller = ref.watch(playbackControllerProvider);
    final storage = ref.watch(libraryStorageProvider);
    final bottomInset = BurnLayout.miniPlayerClearance(
      context,
      hasTrack: playback.hasTrack,
    );

    return detailAsync.when(
      loading: () => const Scaffold(
        backgroundColor: BurnColors.cabinetBg,
        body: Center(
          child: CircularProgressIndicator(color: BurnColors.laserAmber),
        ),
      ),
      error: (err, _) => Scaffold(
        backgroundColor: BurnColors.cabinetBg,
        appBar: AppBar(title: const Text('Playlist')),
        body: Center(child: Text('Error loading playlist: $err')),
      ),
      data: (detail) {
        if (detail == null) {
          return Scaffold(
            backgroundColor: BurnColors.cabinetBg,
            appBar: AppBar(title: const Text('Playlist')),
            body: const Center(child: Text('Playlist not found.')),
          );
        }

        final pl = detail.playlist;
        File? coverFile;
        if (pl.coverPath != null && pl.coverPath!.isNotEmpty) {
          try {
            coverFile = storage.resolveLibraryFile(pl.coverPath!);
          } catch (_) {}
        }
        _syncCoverPalette(coverFile);

        final palette = _extractedPalette ??
            AlbumVisualPalette.fromMetadata(pl.name, 'Playlist');
        final canPop = Navigator.of(context).canPop();
        final screenWidth = MediaQuery.sizeOf(context).width;
        final heroHeight = (screenWidth * 0.78).clamp(300.0, 380.0);

        return Scaffold(
          backgroundColor: palette.deep,
          body: Stack(
            fit: StackFit.expand,
            children: [
              // Continuous palette-matched background flowing behind hero and tracks
              Positioned.fill(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 280),
                  curve: Curves.easeOutCubic,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        palette.base,
                        palette.base,
                        palette.deep,
                      ],
                      stops: const [0.0, 0.44, 1.0],
                    ),
                  ),
                ),
              ),
              CustomScrollView(
                slivers: [
                  // Full-bleed playlist artwork fading seamlessly into palette.base
                  SliverToBoxAdapter(
                    child: SizedBox(
                      height: heroHeight,
                      width: double.infinity,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          FullBleedAlbumArtwork(
                            albumTitle: pl.name,
                            artistName: 'Playlist',
                            coverFile: coverFile,
                            palette: palette,
                            showDiscAccent: false,
                          ),
                          // Top vignette so floating buttons stay crisp
                          Positioned(
                            top: 0,
                            left: 0,
                            right: 0,
                            height: 104,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    Colors.black.withValues(alpha: 0.42),
                                    Colors.transparent,
                                  ],
                                ),
                              ),
                            ),
                          ),
                          // Smooth bottom fade into palette.base
                          Positioned.fill(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    Colors.transparent,
                                    Colors.transparent,
                                    palette.base.withValues(alpha: 0.45),
                                    palette.base.withValues(alpha: 0.88),
                                    palette.base,
                                  ],
                                  stops: const [0.0, 0.38, 0.68, 0.88, 1.0],
                                ),
                              ),
                            ),
                          ),
                          // Playlist identity anchored at the bottom of the fade
                          Positioned(
                            left: BurnSpace.s250,
                            right: BurnSpace.s250,
                            bottom: BurnSpace.s100,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  'PLAYLIST',
                                  style: Theme.of(context)
                                      .textTheme
                                      .labelSmall
                                      ?.copyWith(
                                        color: Colors.white
                                            .withValues(alpha: 0.72),
                                      ),
                                ),
                                const SizedBox(height: BurnSpace.s075),
                                Text(
                                  pl.name,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context)
                                      .textTheme
                                      .headlineMedium,
                                ),
                                if (pl.description != null &&
                                    pl.description!.isNotEmpty) ...[
                                  const SizedBox(height: BurnSpace.s050),
                                  Text(
                                    pl.description!,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14,
                                      color:
                                          Colors.white.withValues(alpha: 0.80),
                                    ),
                                  ),
                                ],
                                const SizedBox(height: BurnSpace.s075),
                                Text(
                                  '${detail.entries.length} ${detail.entries.length == 1 ? 'song' : 'songs'} · ${formatDuration(Duration(milliseconds: detail.totalDurationMs))}',
                                  style:
                                      BurnTextStyles.deckReadoutMuted.copyWith(
                                    fontSize: 12,
                                    color: Colors.white.withValues(alpha: 0.62),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  // Seamless cover-tinted action buttons
                  SliverToBoxAdapter(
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
                            child: FilledButton.icon(
                              key: const Key('playlist_play_btn'),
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
                              onPressed: detail.entries.isEmpty
                                  ? null
                                  : () {
                                      BurnHaptics.tap();
                                      unawaited(controller.playPlaylist(detail));
                                    },
                              icon: const Icon(
                                Icons.play_arrow_rounded,
                                size: 20,
                              ),
                              label: const Text('Play Playlist'),
                            ),
                          ),
                          const SizedBox(width: BurnSpace.s150),
                          Expanded(
                            child: FilledButton.icon(
                              key: const Key('playlist_add_songs_btn'),
                              style: FilledButton.styleFrom(
                                backgroundColor:
                                    Colors.white.withValues(alpha: 0.12),
                                foregroundColor: BurnColors.textPrimary,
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
                              onPressed: () => _openTrackPicker(context),
                              icon: const Icon(
                                Icons.library_add_rounded,
                                size: 18,
                              ),
                              label: const Text('Add Songs'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  // Clean divider-free reorderable tracklist matching Album Detail
                  SliverPadding(
                    padding: EdgeInsets.only(
                      bottom: BurnSpace.s400 + bottomInset,
                    ),
                    sliver: SliverToBoxAdapter(
                      child: detail.entries.isEmpty
                          ? Padding(
                              padding: const EdgeInsets.fromLTRB(
                                BurnSpace.s250,
                                BurnSpace.s150,
                                BurnSpace.s250,
                                BurnSpace.s300,
                              ),
                              child: Text(
                                'Tap "Add Songs" to pick tracks from any album in your library.',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.62),
                                ),
                              ),
                            )
                          : ReorderableListView.builder(
                              shrinkWrap: true,
                              physics: const NeverScrollableScrollPhysics(),
                              itemCount: detail.entries.length,
                              onReorderItem: (oldIndex, newIndex) async {
                                final ids = detail.entries
                                    .map((e) => e.entryId)
                                    .toList(growable: true);
                                final moved = ids.removeAt(oldIndex);
                                ids.insert(newIndex, moved);
                                await ref
                                    .read(playlistRepositoryProvider)
                                    .reorderPlaylistTracks(pl.id, ids);
                              },
                              itemBuilder: (context, index) {
                                final entry = detail.entries[index];
                                final isActive =
                                    playback.album?.id == 'playlist:${pl.id}' &&
                                        playback.currentTrack?.id ==
                                            entry.track.id;

                                return Padding(
                                  key: ValueKey(entry.entryId),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: BurnSpace.s150,
                                    vertical: BurnSpace.s025,
                                  ),
                                  child: Material(
                                    color: isActive
                                        ? palette.accent.withValues(alpha: 0.12)
                                        : Colors.transparent,
                                    borderRadius:
                                        BorderRadius.circular(BurnRadius.sm),
                                    clipBehavior: Clip.antiAlias,
                                    child: ListTile(
                                      minVerticalPadding: BurnSpace.s100,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(
                                          BurnRadius.sm,
                                        ),
                                      ),
                                      contentPadding: const EdgeInsets.only(
                                        left: BurnSpace.s150,
                                        right: BurnSpace.s050,
                                      ),
                                      leading: SizedBox(
                                        width: 28,
                                        child: Center(
                                          child: Text(
                                            '${index + 1}'.padLeft(2, '0'),
                                            style: isActive
                                                ? BurnTextStyles.deckReadout
                                                    .copyWith(
                                                    color: palette.accent,
                                                  )
                                                : BurnTextStyles
                                                    .deckReadoutMuted
                                                    .copyWith(
                                                    color: Colors.white
                                                        .withValues(
                                                      alpha: 0.56,
                                                    ),
                                                  ),
                                          ),
                                        ),
                                      ),
                                      title: Text(
                                        entry.track.title,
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
                                        '${entry.artistName} · ${entry.albumTitle}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: Colors.white
                                              .withValues(alpha: 0.54),
                                        ),
                                      ),
                                      trailing: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            formatDuration(
                                              entry.track.duration,
                                            ),
                                            style: BurnTextStyles
                                                .deckReadoutMuted
                                                .copyWith(
                                              color: Colors.white
                                                  .withValues(alpha: 0.62),
                                            ),
                                          ),
                                          IconButton(
                                            tooltip: 'Remove from playlist',
                                            constraints: const BoxConstraints(
                                              minWidth: BurnTouch.minTarget,
                                              minHeight: BurnTouch.minTarget,
                                            ),
                                            icon: Icon(
                                              Icons
                                                  .remove_circle_outline_rounded,
                                              size: 20,
                                              color: Colors.white
                                                  .withValues(alpha: 0.48),
                                            ),
                                            onPressed: () => ref
                                                .read(
                                                  playlistRepositoryProvider,
                                                )
                                                .removeTrackFromPlaylist(
                                                  entry.entryId,
                                                ),
                                          ),
                                          ReorderableDragStartListener(
                                            index: index,
                                            child: Padding(
                                              padding: const EdgeInsets.only(
                                                right: BurnSpace.s100,
                                              ),
                                              child: Icon(
                                                Icons.drag_handle_rounded,
                                                size: 20,
                                                color: Colors.white
                                                    .withValues(alpha: 0.32),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      onTap: () {
                                        BurnHaptics.tap();
                                        unawaited(
                                          controller.playPlaylist(
                                            detail,
                                            initialTrackIndex: index,
                                          ),
                                        );
                                      },
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                  ),
                ],
              ),
              // Floating translucent top bar pinned over the full-bleed hero
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      BurnSpace.s150,
                      BurnSpace.s100,
                      BurnSpace.s150,
                      0,
                    ),
                    child: Row(
                      children: [
                        if (canPop)
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.36),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.10),
                              ),
                            ),
                            child: IconButton(
                              tooltip: 'Back',
                              constraints: const BoxConstraints(
                                minWidth: BurnTouch.minTarget,
                                minHeight: BurnTouch.minTarget,
                              ),
                              onPressed: () => Navigator.of(context).maybePop(),
                              icon: const Icon(
                                Icons.arrow_back_rounded,
                                size: 20,
                                color: BurnColors.textPrimary,
                              ),
                            ),
                          ),
                        const Spacer(),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.36),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.10),
                            ),
                          ),
                          child: IconButton(
                            key: const Key('playlist_add_songs_icon_btn'),
                            tooltip: 'Add Songs from Library',
                            constraints: const BoxConstraints(
                              minWidth: BurnTouch.minTarget,
                              minHeight: BurnTouch.minTarget,
                            ),
                            icon: const Icon(
                              Icons.playlist_add_rounded,
                              size: 20,
                              color: BurnColors.textPrimary,
                            ),
                            onPressed: () => _openTrackPicker(context),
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
      },
    );
  }
}
