import 'package:flutter/material.dart';

import '../../../core/models/models.dart';
import '../../../core/theme/theme.dart';

/// Multi-select picker allowing users to add songs from different existing
/// albums in their library into a [Playlist].
class PlaylistTrackPickerSheet extends StatefulWidget {
  const PlaylistTrackPickerSheet({
    super.key,
    required this.albums,
  });

  final List<AlbumDetail> albums;

  @override
  State<PlaylistTrackPickerSheet> createState() =>
      _PlaylistTrackPickerSheetState();
}

class _PlaylistTrackPickerSheetState extends State<PlaylistTrackPickerSheet> {
  final Set<String> _selectedTrackIds = {};
  String _searchQuery = '';

  @override
  Widget build(BuildContext context) {
    final q = _searchQuery.trim().toLowerCase();
    final filteredAlbums = widget.albums.where((detail) {
      if (q.isEmpty) return true;
      if (detail.album.title.toLowerCase().contains(q) ||
          detail.artist.name.toLowerCase().contains(q)) {
        return true;
      }
      return detail.tracks.any((t) => t.title.toLowerCase().contains(q));
    }).toList();

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.78,
      maxChildSize: 0.94,
      minChildSize: 0.45,
      builder: (context, scrollController) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('ADD SONGS FROM LIBRARY',
                          style: BurnTextStyles.rackLabel),
                      SizedBox(height: 2),
                      Text(
                        'Pick Tracks Across Albums',
                        style: TextStyle(
                            fontSize: 19, fontWeight: FontWeight.w800),
                      ),
                    ],
                  ),
                ),
                FilledButton(
                  key: const Key('picker_add_selected_btn'),
                  onPressed: _selectedTrackIds.isEmpty
                      ? null
                      : () => Navigator.of(context)
                          .pop(_selectedTrackIds.toList(growable: false)),
                  child: Text('Add (${_selectedTrackIds.length})'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('playlist_picker_search_field'),
              onChanged: (v) => setState(() => _searchQuery = v),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search_rounded),
                hintText: 'Filter by artist, album, or track',
              ),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: filteredAlbums.isEmpty
                  ? const Center(
                      child: Text(
                        'No albums in library yet.',
                        style: TextStyle(color: BurnColors.textSecondary),
                      ),
                    )
                  : ListView.builder(
                      controller: scrollController,
                      itemCount: filteredAlbums.length,
                      itemBuilder: (context, idx) {
                        final detail = filteredAlbums[idx];
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(top: 10, bottom: 4),
                              child: Text(
                                '${detail.artist.name} — ${detail.album.title}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  color: BurnColors.laserAmber,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                            for (final track in detail.tracks)
                              CheckboxListTile(
                                key: Key('picker_track_${track.id}'),
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                value: _selectedTrackIds.contains(track.id),
                                onChanged: (checked) {
                                  setState(() {
                                    if (checked == true) {
                                      _selectedTrackIds.add(track.id);
                                    } else {
                                      _selectedTrackIds.remove(track.id);
                                    }
                                  });
                                },
                                title: Text(
                                  track.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(
                                  formatDuration(track.duration),
                                  style: const TextStyle(
                                      color: BurnColors.textMuted,
                                      fontSize: 11.5),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Quick sheet to add a single track from an album into an existing or new playlist.
class AddTrackToPlaylistSheet extends StatefulWidget {
  const AddTrackToPlaylistSheet({
    super.key,
    required this.track,
    required this.playlists,
    required this.onSelectPlaylist,
    required this.onCreateAndAdd,
  });

  final Track track;
  final List<Playlist> playlists;
  final Future<void> Function(String playlistId) onSelectPlaylist;
  final Future<void> Function(String newPlaylistName) onCreateAndAdd;

  @override
  State<AddTrackToPlaylistSheet> createState() =>
      _AddTrackToPlaylistSheetState();
}

class _AddTrackToPlaylistSheetState extends State<AddTrackToPlaylistSheet> {
  final _newNameCtrl = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _newNameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        bottom: MediaQuery.viewInsetsOf(context).bottom + 24,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('ADD TO PLAYLIST', style: BurnTextStyles.rackLabel),
            const SizedBox(height: 4),
            Text(
              widget.track.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('quick_playlist_name_field'),
                    controller: _newNameCtrl,
                    decoration: const InputDecoration(
                      hintText: 'Create new playlist…',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  key: const Key('quick_playlist_create_btn'),
                  onPressed: _busy
                      ? null
                      : () async {
                          final name = _newNameCtrl.text.trim();
                          if (name.isEmpty) return;
                          setState(() => _busy = true);
                          await widget.onCreateAndAdd(name);
                          if (context.mounted) Navigator.of(context).pop();
                        },
                  child: const Text('Create'),
                ),
              ],
            ),
            if (widget.playlists.isNotEmpty) ...[
              const SizedBox(height: 12),
              const Divider(),
              for (final pl in widget.playlists)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.queue_music_rounded,
                      color: BurnColors.laserCyan),
                  title: Text(pl.name),
                  subtitle: Text('${pl.trackCount} songs'),
                  onTap: _busy
                      ? null
                      : () async {
                          setState(() => _busy = true);
                          await widget.onSelectPlaylist(pl.id);
                          if (context.mounted) Navigator.of(context).pop();
                        },
                ),
            ],
          ],
        ),
      ),
    );
  }
}
