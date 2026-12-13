import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../core/models/models.dart';
import '../../../core/theme/theme.dart';
import '../../player/domain/playback_state.dart';
import 'playlist_track_picker_sheet.dart';

/// Detail view for a cross-album [Playlist], supporting hero playback,
/// adding songs across existing library albums, drag-to-reorder, and removal.
class PlaylistDetailView extends ConsumerWidget {
  const PlaylistDetailView({
    super.key,
    required this.playlistId,
  });

  final String playlistId;

  Future<void> _openTrackPicker(BuildContext context, WidgetRef ref) async {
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
          .addTracksToPlaylist(playlistId, selectedTrackIds);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final detailAsync = ref.watch(playlistDetailProvider(playlistId));
    final playback =
        ref.watch(playbackStateProvider).valueOrNull ?? const BurnPlaybackState();
    final controller = ref.watch(playbackControllerProvider);
    final storage = ref.watch(libraryStorageProvider);
    final bottomInset = playback.hasTrack ? 96.0 : 0.0;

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

        return Scaffold(
          backgroundColor: BurnColors.cabinetBg,
          appBar: AppBar(
            title: const Text('PLAYLIST'),
            actions: [
              IconButton(
                key: const Key('playlist_add_songs_icon_btn'),
                tooltip: 'Add Songs from Library',
                icon: const Icon(Icons.playlist_add_rounded),
                onPressed: () => _openTrackPicker(context, ref),
              ),
            ],
          ),
          body: ListView(
            padding: EdgeInsets.fromLTRB(18, 12, 18, 32 + bottomInset),
            children: [
              Row(
                children: [
                  JewelCaseArt(
                    albumTitle: pl.name,
                    artistName: 'Playlist',
                    coverFile: coverFile,
                    size: 108,
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          pl.name,
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -0.3,
                          ),
                        ),
                        if (pl.description != null &&
                            pl.description!.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            pl.description!,
                            style: const TextStyle(
                              color: BurnColors.textSecondary,
                              fontSize: 13,
                            ),
                          ),
                        ],
                        const SizedBox(height: 6),
                        Text(
                          '${detail.entries.length} ${detail.entries.length == 1 ? 'song' : 'songs'} • ${formatDuration(Duration(milliseconds: detail.totalDurationMs))}',
                          style: BurnTextStyles.deckReadoutMuted,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      key: const Key('playlist_play_btn'),
                      onPressed: detail.entries.isEmpty
                          ? null
                          : () {
                              BurnHaptics.tap();
                              unawaited(controller.playPlaylist(detail));
                            },
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: const Text('Play Playlist'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const Key('playlist_add_songs_btn'),
                      onPressed: () => _openTrackPicker(context, ref),
                      icon: const Icon(Icons.library_add_rounded, size: 18),
                      label: const Text('Add Songs'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              if (detail.entries.isEmpty)
                Container(
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: BurnColors.cabinetSurface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: BurnColors.cabinetBorder),
                  ),
                  child: const Text(
                    'Tap "Add Songs" to pick tracks from any album in your library.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: BurnColors.textSecondary),
                  ),
                )
              else
                ReorderableListView.builder(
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
                            playback.currentTrack?.id == entry.track.id;

                    return Card(
                      key: ValueKey(entry.entryId),
                      color: BurnColors.cabinetSurface,
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        leading: Text(
                          '${index + 1}'.padLeft(2, '0'),
                          style: isActive
                              ? BurnTextStyles.deckReadout
                                  .copyWith(color: BurnColors.laserAmber)
                              : BurnTextStyles.deckReadoutMuted,
                        ),
                        title: Text(
                          entry.track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: isActive
                                ? BurnColors.laserAmber
                                : BurnColors.textPrimary,
                          ),
                        ),
                        subtitle: Text(
                          '${entry.artistName} • ${entry.albumTitle}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: BurnColors.textSecondary,
                          ),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              formatDuration(entry.track.duration),
                              style: BurnTextStyles.deckReadoutMuted,
                            ),
                            IconButton(
                              tooltip: 'Remove from playlist',
                              icon: const Icon(
                                Icons.remove_circle_outline_rounded,
                                size: 19,
                                color: BurnColors.statusError,
                              ),
                              onPressed: () => ref
                                  .read(playlistRepositoryProvider)
                                  .removeTrackFromPlaylist(entry.entryId),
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
                    );
                  },
                ),
            ],
          ),
        );
      },
    );
  }
}
