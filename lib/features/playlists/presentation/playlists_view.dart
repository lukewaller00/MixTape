import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/providers.dart';
import '../../../app/router.dart';
import '../../../core/models/models.dart';
import '../../../core/theme/theme.dart';
import '../../player/domain/playback_state.dart';

/// Cross-album Playlists screen (`playlists` + `playlist_tracks`, v1.1).
/// Unlike Custom Albums (which only accept newly downloaded/spliced files),
/// Playlists mix songs picked from different existing albums in your library.
class PlaylistsView extends ConsumerWidget {
  const PlaylistsView({
    super.key,
    this.bottomInset = 0,
  });

  final double bottomInset;

  Future<void> _showPlaylistDialog(
    BuildContext context,
    WidgetRef ref, {
    Playlist? existing,
  }) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final descCtrl = TextEditingController(text: existing?.description ?? '');

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(existing == null ? 'New Playlist' : 'Rename Playlist'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const Key('playlist_name_field'),
              controller: nameCtrl,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Playlist Name',
                hintText: 'e.g. Late Night Mix',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('playlist_description_field'),
              controller: descCtrl,
              decoration: const InputDecoration(
                labelText: 'Description (optional)',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('playlist_dialog_save_btn'),
            onPressed: () {
              if (nameCtrl.text.trim().isEmpty) return;
              Navigator.of(ctx).pop(true);
            },
            child: Text(existing == null ? 'Create' : 'Save'),
          ),
        ],
      ),
    );

    if (ok != true) return;
    final repo = ref.read(playlistRepositoryProvider);
    final name = nameCtrl.text.trim();
    final desc = descCtrl.text.trim();

    if (existing == null) {
      final created = await repo.createPlaylist(
        name: name,
        description: desc.isEmpty ? null : desc,
      );
      if (context.mounted) {
        unawaited(context.push(BurnRoutes.playlistDetail(created.id)));
      }
    } else {
      await repo.updatePlaylist(
        existing.id,
        name: name,
        description: desc.isEmpty ? null : desc,
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playlistsAsync = ref.watch(playlistsProvider);
    final storage = ref.watch(libraryStorageProvider);
    final playback =
        ref.watch(playbackStateProvider).valueOrNull ?? const BurnPlaybackState();
    final effectiveBottomInset = BurnLayout.miniPlayerClearance(
      context,
      hasTrack: playback.hasTrack,
      includeFloatingNav: true,
    );
    final windowClass = BurnBreakpoints.of(context);
    final pageMargin = BurnBreakpoints.pageMargin(context);

    return Scaffold(
      backgroundColor: BurnColors.cabinetBg,
      appBar: AppBar(
        titleSpacing: pageMargin,
        title: Text(
          'Playlists',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        actions: [
          Padding(
            padding: EdgeInsets.only(right: pageMargin),
            child: FilledButton.icon(
              key: const Key('create_playlist_btn'),
              style: FilledButton.styleFrom(
                minimumSize: const Size(
                  BurnTouch.minTarget,
                  BurnTouch.minTarget,
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: BurnSpace.s200,
                  vertical: BurnSpace.s100,
                ),
                shape: const StadiumBorder(),
              ),
              onPressed: () => _showPlaylistDialog(context, ref),
              icon: const Icon(Icons.playlist_add_rounded, size: 18),
              label: const Text('New Playlist'),
            ),
          ),
        ],
      ),
      body: playlistsAsync.when(
        loading: () => const Center(
          child: CircularProgressIndicator(color: BurnColors.laserAmber),
        ),
        error: (err, _) => Center(
          child: Text(
            'Could not load playlists: $err',
            style: const TextStyle(color: BurnColors.statusError),
          ),
        ),
        data: (playlists) {
          if (playlists.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(BurnSpace.s300),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 360),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: BurnSpace.s800,
                        height: BurnSpace.s800,
                        decoration: BoxDecoration(
                          color: BurnColors.laserCyanDim,
                          borderRadius: BorderRadius.circular(BurnRadius.md),
                        ),
                        child: const Icon(
                          Icons.queue_music_rounded,
                          size: 32,
                          color: BurnColors.laserCyan,
                        ),
                      ),
                      const SizedBox(height: BurnSpace.s200),
                      Text(
                        'No Playlists Yet',
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      const SizedBox(height: BurnSpace.s100),
                      Text(
                        'Mix favorite tracks from different albums in your library into custom playback lists.',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              color: BurnColors.textSecondary,
                            ),
                      ),
                      const SizedBox(height: BurnSpace.s300),
                      FilledButton.icon(
                        key: const Key('empty_create_playlist_btn'),
                        onPressed: () => _showPlaylistDialog(context, ref),
                        icon: const Icon(Icons.add_rounded),
                        label: const Text('Create First Playlist'),
                      ),
                    ],
                  ),
                ),
              ),
            );
          }

          Widget buildPlaylistTile(Playlist pl) {
            File? coverFile;
            if (pl.coverPath != null && pl.coverPath!.isNotEmpty) {
              try {
                coverFile = storage.resolveLibraryFile(pl.coverPath!);
              } catch (_) {}
            }

            return ListTile(
              key: Key('playlist_card_${pl.id}'),
              minVerticalPadding: BurnSpace.s100,
              contentPadding: EdgeInsets.symmetric(
                horizontal: windowClass == WindowClass.compact
                    ? pageMargin
                    : BurnSpace.s150,
                vertical: BurnSpace.s100,
              ),
              leading: JewelCaseArt(
                albumTitle: pl.name,
                artistName: 'Playlist',
                coverFile: coverFile,
                size: 56,
                borderRadius: BurnRadius.xs,
              ),
              title: Text(
                pl.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              subtitle: Text(
                '${pl.trackCount} ${pl.trackCount == 1 ? 'song' : 'songs'}'
                '${pl.description != null ? ' · ${pl.description}' : ''}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              trailing: PopupMenuButton<String>(
                constraints: const BoxConstraints(
                  minWidth: BurnTouch.minTarget,
                  minHeight: BurnTouch.minTarget,
                ),
                icon: const Icon(
                  Icons.more_vert_rounded,
                  size: 20,
                  color: BurnColors.textSecondary,
                ),
                onSelected: (choice) async {
                  if (choice == 'rename') {
                    await _showPlaylistDialog(context, ref, existing: pl);
                  } else if (choice == 'delete') {
                    await ref
                        .read(playlistRepositoryProvider)
                        .deletePlaylist(pl.id);
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'rename', child: Text('Rename')),
                  PopupMenuItem(
                    value: 'delete',
                    child: Text(
                      'Delete',
                      style: TextStyle(color: BurnColors.statusError),
                    ),
                  ),
                ],
              ),
              onTap: () {
                BurnHaptics.tap();
                unawaited(context.push(BurnRoutes.playlistDetail(pl.id)));
              },
            );
          }

          if (windowClass != WindowClass.compact) {
            return GridView.builder(
              key: const Key('playlists_list'),
              padding: EdgeInsets.fromLTRB(
                pageMargin,
                BurnSpace.s150,
                pageMargin,
                BurnSpace.s300 + effectiveBottomInset,
              ),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: BurnSpace.s200,
                crossAxisSpacing: BurnSpace.s200,
                mainAxisExtent: 84,
              ),
              itemCount: playlists.length,
              itemBuilder: (context, index) => Material(
                color: BurnColors.cabinetSurface,
                borderRadius: BorderRadius.circular(BurnRadius.md),
                clipBehavior: Clip.antiAlias,
                child: Center(child: buildPlaylistTile(playlists[index])),
              ),
            );
          }

          return ListView.builder(
            key: const Key('playlists_list'),
            padding: EdgeInsets.fromLTRB(
              0,
              BurnSpace.s100,
              0,
              BurnSpace.s300 + effectiveBottomInset,
            ),
            itemCount: playlists.length,
            itemBuilder: (context, index) => buildPlaylistTile(playlists[index]),
          );
        },
      ),
    );
  }
}
