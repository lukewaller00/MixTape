import 'dart:io';

import 'package:flutter/material.dart';

import '../../../core/models/library_models.dart';
import '../../../core/theme/theme.dart';

/// Tactile jewel-case Album Detail screen featuring a prominent hero
/// **"Burn Copy"** CTA, CD-R provenance badge, and ordered album-first
/// tracklist (`docs/PRD.md` §4 Journey B & C).
class AlbumDetailView extends StatelessWidget {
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

  @override
  Widget build(BuildContext context) {
    final album = detail.album;
    final tracks = detail.tracks;
    final totalDuration = Duration(milliseconds: detail.totalDurationMs);
    final hasMultiDisc = tracks.map((t) => t.discNumber).toSet().length > 1;

    final metaParts = <String>[
      if (album.releaseYear != null) '${album.releaseYear}',
      '${tracks.length} ${tracks.length == 1 ? 'track' : 'tracks'}',
      if (detail.totalDurationMs > 0) formatDuration(totalDuration),
      formatBytes(album.totalBytes),
    ];

    return Scaffold(
      backgroundColor: BurnColors.cabinetBg,
      appBar: AppBar(
        title: Text(
          album.isBurnedCd
              ? 'BURNED CD-R'
              : (album.isCustom ? 'CUSTOM ALBUM' : 'JEWEL CASE'),
          style: BurnTextStyles.rackLabel.copyWith(fontSize: 12),
        ),
        centerTitle: true,
        actions: [
          if (onEditAlbum != null)
            IconButton(
              key: const Key('album_detail_edit_btn'),
              tooltip: 'Edit Album Metadata',
              icon: const Icon(Icons.edit_outlined),
              onPressed: () {
                BurnHaptics.tap();
                onEditAlbum!();
              },
            ),
          PopupMenuButton<String>(
            key: const Key('album_detail_menu'),
            color: BurnColors.cabinetElevated,
            onSelected: (choice) {
              if (choice == 'edit' && onEditAlbum != null) {
                onEditAlbum!();
              } else if (choice == 'reorder' && onReorderTracks != null) {
                _openReorderDialog(context, tracks);
              } else if (choice == 'delete') {
                _confirmDelete(context, album);
              }
            },
            itemBuilder: (_) => [
              if (onEditAlbum != null)
                const PopupMenuItem<String>(
                  value: 'edit',
                  child: Row(
                    children: [
                      Icon(Icons.edit_outlined, size: 20),
                      SizedBox(width: 10),
                      Text('Edit Album Metadata'),
                    ],
                  ),
                ),
              if (onReorderTracks != null && tracks.length > 1)
                const PopupMenuItem<String>(
                  value: 'reorder',
                  child: Row(
                    children: [
                      Icon(Icons.reorder_rounded, size: 20),
                      SizedBox(width: 10),
                      Text('Reorder Tracks'),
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
                    Text(
                      'Delete Album',
                      style: TextStyle(color: BurnColors.statusError),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 18),
              child: Column(
                children: [
                  // Hero Jewel Case artwork
                  JewelCaseArt(
                    key: const Key('album_detail_jewel_case'),
                    albumTitle: album.title,
                    artistName: album.artistName,
                    coverFile: coverFile,
                    isBurnedCd: album.isBurnedCd,
                    size: 214,
                    borderRadius: 10,
                  ),
                  const SizedBox(height: 18),
                  Text(
                    album.title,
                    key: const Key('album_detail_title'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 23,
                      fontWeight: FontWeight.w900,
                      letterSpacing: -0.4,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    album.artistName,
                    key: const Key('album_detail_artist'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: BurnColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    metaParts.join(' • '),
                    style: BurnTextStyles.deckReadoutMuted,
                  ),
                  if (album.isBurnedCd) ...[
                    const SizedBox(height: 12),
                    CdrProvenanceBadge(
                      key: const Key('album_detail_provenance'),
                      burnedFromName: album.burnedFromName,
                      burnedAt: album.burnedAt,
                    ),
                  ],
                  const SizedBox(height: 20),
                  // HERO CTA: Burn Copy (sharing is the hero experience!)
                  SizedBox(
                    width: double.infinity,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: BurnGradients.heroBurnCta,
                        borderRadius: BorderRadius.circular(14),
                        boxShadow: [
                          BoxShadow(
                            color: BurnColors.laserAmber.withValues(alpha: 0.34),
                            blurRadius: 20,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          key: const Key('album_detail_burn_copy_btn'),
                          borderRadius: BorderRadius.circular(14),
                          onTap: () {
                            BurnHaptics.lockOnPulse();
                            onBurnCopy();
                          },
                          child: const Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 14,
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.album_rounded,
                                  color: Color(0xFF190A02),
                                  size: 24,
                                ),
                                SizedBox(width: 10),
                                Flexible(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        'Burn Copy',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w900,
                                          color: Color(0xFF190A02),
                                        ),
                                      ),
                                      Text(
                                        'Touch phones • Radar • QR',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFF3E1804),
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
                    ),
                  ),
                  const SizedBox(height: 10),
                  // Secondary Play Album action
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      key: const Key('album_detail_play_btn'),
                      onPressed: tracks.isEmpty
                          ? null
                          : () {
                              BurnHaptics.tap();
                              onPlayTrack(0);
                            },
                      icon: const Icon(Icons.play_arrow_rounded, size: 22),
                      label: const Text('Play Album'),
                    ),
                  ),
                ],
              ),
            ),
          ),
          // Tracklist header
          SliverToBoxAdapter(
            child: Container(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
              decoration: const BoxDecoration(
                color: BurnColors.cabinetSurface,
                border: Border(
                  top: BorderSide(color: BurnColors.cabinetHairline),
                  bottom: BorderSide(color: BurnColors.cabinetHairline),
                ),
              ),
              child: const Row(
                children: [
                  Text('TRACKLIST', style: BurnTextStyles.rackLabel),
                  Spacer(),
                  Text('DURATION', style: BurnTextStyles.rackLabel),
                ],
              ),
            ),
          ),
          // Ordered tracks
          SliverPadding(
            padding: EdgeInsets.only(bottom: 32 + bottomInset),
            sliver: SliverList.separated(
              itemCount: tracks.length,
              separatorBuilder: (_, _) => const Divider(indent: 58),
              itemBuilder: (context, index) {
                final track = tracks[index];
                final showDiscBanner = hasMultiDisc &&
                    (index == 0 || tracks[index - 1].discNumber != track.discNumber);
                final isActive = track.id == activeTrackId;
                final codecBadge = _codecTag(track.mimeType);

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (showDiscBanner)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
                        child: Text(
                          'DISC ${track.discNumber}',
                          style: BurnTextStyles.rackLabel.copyWith(
                            color: BurnColors.laserCyan,
                          ),
                        ),
                      ),
                    ListTile(
                      key: Key('album_track_$index'),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 2,
                      ),
                      leading: SizedBox(
                        width: 28,
                        child: Center(
                          child: isActive
                              ? Icon(
                                  isPlaying
                                      ? Icons.graphic_eq_rounded
                                      : Icons.pause_circle_outline_rounded,
                                  color: BurnColors.laserAmber,
                                  size: 20,
                                )
                              : Text(
                                  track.trackNumber.toString().padLeft(2, '0'),
                                  style: BurnTextStyles.deckReadoutMuted,
                                ),
                        ),
                      ),
                      title: Text(
                        track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: isActive ? FontWeight.w800 : FontWeight.w600,
                          color: isActive
                              ? BurnColors.laserAmber
                              : BurnColors.textPrimary,
                        ),
                      ),
                      subtitle: Text(
                        '$codecBadge • ${formatBytes(track.fileSizeBytes)}',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: BurnColors.textMuted,
                        ),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            formatDuration(track.duration),
                            style: BurnTextStyles.deckReadoutMuted,
                          ),
                          if (onEditTrack != null ||
                              onAddTrackToPlaylist != null ||
                              onDeleteTrack != null)
                            PopupMenuButton<String>(
                              key: Key('album_track_menu_$index'),
                              icon: const Icon(
                                Icons.more_vert_rounded,
                                size: 19,
                                color: BurnColors.textSecondary,
                              ),
                              color: BurnColors.cabinetElevated,
                              onSelected: (choice) {
                                if (choice == 'edit' && onEditTrack != null) {
                                  onEditTrack!(track);
                                } else if (choice == 'playlist' &&
                                    onAddTrackToPlaylist != null) {
                                  onAddTrackToPlaylist!(track);
                                } else if (choice == 'delete' &&
                                    onDeleteTrack != null) {
                                  onDeleteTrack!(track);
                                }
                              },
                              itemBuilder: (_) => [
                                if (onEditTrack != null)
                                  const PopupMenuItem(
                                    value: 'edit',
                                    child: Text('Edit Track & Filename'),
                                  ),
                                if (onAddTrackToPlaylist != null)
                                  const PopupMenuItem(
                                    value: 'playlist',
                                    child: Text('Add to Playlist'),
                                  ),
                                if (onDeleteTrack != null)
                                  const PopupMenuItem(
                                    value: 'delete',
                                    child: Text(
                                      'Delete Track',
                                      style: TextStyle(
                                          color: BurnColors.statusError),
                                    ),
                                  ),
                              ],
                            ),
                        ],
                      ),
                      onTap: () {
                        BurnHaptics.tap();
                        onPlayTrack(index);
                      },
                    ),
                  ],
                );
              },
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
      onDeleteAlbum();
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
    if (saved == true && onReorderTracks != null) {
      await onReorderTracks!(mutable.map((t) => t.id).toList());
    }
  }
}
