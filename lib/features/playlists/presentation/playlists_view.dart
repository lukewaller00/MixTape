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
    final effectiveBottomInset = playback.hasTrack ? 96.0 : bottomInset;

    return Scaffold(
      backgroundColor: BurnColors.cabinetBg,
      appBar: AppBar(
        title: const Text('PLAYLISTS'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton.icon(
              key: const Key('create_playlist_btn'),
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
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 68,
                      height: 68,
                      decoration: BoxDecoration(
                        color: BurnColors.laserCyanDim,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: const Icon(
                        Icons.queue_music_rounded,
                        size: 36,
                        color: BurnColors.laserCyan,
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'No Playlists Yet',
                      style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Mix favorite tracks from different albums in your library into custom playback lists.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: BurnColors.textSecondary,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 18),
                    FilledButton.icon(
                      key: const Key('empty_create_playlist_btn'),
                      onPressed: () => _showPlaylistDialog(context, ref),
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('Create First Playlist'),
                    ),
                  ],
                ),
              ),
            );
          }

          return ListView.separated(
            key: const Key('playlists_list'),
            padding: EdgeInsets.fromLTRB(16, 14, 16, 24 + effectiveBottomInset),
            itemCount: playlists.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final pl = playlists[index];
              File? coverFile;
              if (pl.coverPath != null && pl.coverPath!.isNotEmpty) {
                try {
                  coverFile = storage.resolveLibraryFile(pl.coverPath!);
                } catch (_) {}
              }

              return Card(
                key: Key('playlist_card_${pl.id}'),
                color: BurnColors.cabinetSurface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: const BorderSide(color: BurnColors.cabinetBorder),
                ),
                child: ListTile(
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  leading: JewelCaseArt(
                    albumTitle: pl.name,
                    artistName: 'Playlist',
                    coverFile: coverFile,
                    size: 56,
                    borderRadius: 8,
                  ),
                  title: Text(
                    pl.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  subtitle: Text(
                    '${pl.trackCount} ${pl.trackCount == 1 ? 'song' : 'songs'}'
                    '${pl.description != null ? ' • ${pl.description}' : ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: BurnColors.textSecondary),
                  ),
                  trailing: PopupMenuButton<String>(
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
                ),
              );
            },
          );
        },
      ),
    );
  }
}
