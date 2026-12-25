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
  final _searchCtrl = TextEditingController();
  String _searchQuery = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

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
    final bottomSafe = MediaQuery.paddingOf(context).bottom;

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.78,
      maxChildSize: 0.94,
      minChildSize: 0.45,
      builder: (context, scrollController) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: BurnSpace.s250),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: BurnSpace.s150),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'ADD SONGS FROM LIBRARY',
                          style: BurnTextStyles.rackLabel,
                        ),
                        const SizedBox(height: BurnSpace.s025),
                        Text(
                          'Pick Tracks Across Albums',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: BurnSpace.s150),
                  FilledButton(
                    key: const Key('picker_add_selected_btn'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(
                        BurnTouch.minTarget,
                        BurnTouch.minTarget,
                      ),
                      disabledBackgroundColor: BurnColors.cabinetSurfaceAlt,
                      disabledForegroundColor: BurnColors.textMuted,
                      shape: const StadiumBorder(),
                    ),
                    onPressed: _selectedTrackIds.isEmpty
                        ? null
                        : () => Navigator.of(context)
                            .pop(_selectedTrackIds.toList(growable: false)),
                    child: Text('Add (${_selectedTrackIds.length})'),
                  ),
                ],
              ),
            ),
            TextField(
              key: const Key('playlist_picker_search_field'),
              controller: _searchCtrl,
              onChanged: (v) => setState(() => _searchQuery = v),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        tooltip: 'Clear search',
                        constraints: const BoxConstraints(
                          minWidth: BurnTouch.minTarget,
                          minHeight: BurnTouch.minTarget,
                        ),
                        onPressed: () {
                          _searchCtrl.clear();
                          setState(() => _searchQuery = '');
                        },
                        icon: const Icon(Icons.close_rounded, size: 18),
                      )
                    : null,
                hintText: 'Filter by artist, album, or track',
              ),
            ),
            const SizedBox(height: BurnSpace.s150),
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
                      padding: EdgeInsets.only(
                        bottom: bottomSafe + BurnSpace.s300,
                      ),
                      itemCount: filteredAlbums.length,
                      itemBuilder: (context, idx) {
                        final detail = filteredAlbums[idx];
                        final albumTrackIds =
                            detail.tracks.map((t) => t.id).toSet();
                        final allSelected = albumTrackIds.isNotEmpty &&
                            albumTrackIds.every(_selectedTrackIds.contains);

                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(
                                top: BurnSpace.s200,
                                bottom: BurnSpace.s050,
                              ),
                              child: Row(
                                children: [
                                  JewelCaseArt(
                                    albumTitle: detail.album.title,
                                    artistName: detail.artist.name,
                                    size: 32,
                                    borderRadius: 6,
                                  ),
                                  const SizedBox(width: BurnSpace.s150),
                                  Expanded(
                                    child: Text(
                                      '${detail.artist.name} — ${detail.album.title}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        color: BurnColors.laserAmber,
                                        fontSize: 14,
                                      ),
                                    ),
                                  ),
                                  TextButton(
                                    onPressed: () {
                                      setState(() {
                                        if (allSelected) {
                                          _selectedTrackIds
                                              .removeAll(albumTrackIds);
                                        } else {
                                          _selectedTrackIds
                                              .addAll(albumTrackIds);
                                        }
                                      });
                                    },
                                    child: Text(
                                      allSelected ? 'Clear' : 'Select All',
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            for (final track in detail.tracks)
                              CheckboxListTile(
                                key: Key('picker_track_${track.id}'),
                                dense: false,
                                contentPadding: EdgeInsets.zero,
                                activeColor: BurnColors.laserAmber,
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
                                  style: BurnTextStyles.deckReadoutMuted
                                      .copyWith(color: BurnColors.textMuted),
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
        left: BurnSpace.s250,
        right: BurnSpace.s250,
        bottom: BurnLayout.modalBottomPadding(context),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('ADD TO PLAYLIST', style: BurnTextStyles.rackLabel),
            const SizedBox(height: BurnSpace.s050),
            Text(
              widget.track.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: BurnSpace.s200),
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
                const SizedBox(width: BurnSpace.s100),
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
              const SizedBox(height: BurnSpace.s200),
              for (final pl in widget.playlists)
                ListTile(
                  minVerticalPadding: BurnSpace.s100,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(
                    Icons.queue_music_rounded,
                    color: BurnColors.laserCyan,
                  ),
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
