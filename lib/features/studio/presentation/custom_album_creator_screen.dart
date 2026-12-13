import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;

import '../../../app/providers.dart';
import '../../../app/router.dart';
import '../../../core/audio/audio_codec_policy.dart';
import '../../../core/theme/theme.dart';
import '../data/audio_studio_service.dart';
import '../data/custom_album_builder_service.dart';
import 'audio_splicer_screen.dart';

/// Studio screen for formulating a **Custom Album** (`source_type = 'custom'`)
/// exclusively from newly downloaded, external, or Audio-Splicer-exported tracks.
///
/// Existing library album tracks cannot be added here (those belong in Playlists).
class CustomAlbumCreatorScreen extends ConsumerStatefulWidget {
  const CustomAlbumCreatorScreen({
    super.key,
    this.initialExternalPaths = const [],
  });

  final List<String> initialExternalPaths;

  @override
  ConsumerState<CustomAlbumCreatorScreen> createState() =>
      _CustomAlbumCreatorScreenState();
}

class _CustomAlbumCreatorScreenState
    extends ConsumerState<CustomAlbumCreatorScreen> {
  final _titleController = TextEditingController();
  final _artistController = TextEditingController();
  final _yearController = TextEditingController();

  final List<CustomAlbumDraftTrack> _tracks = [];
  String? _coverPath;
  bool _isBusy = false;
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    if (widget.initialExternalPaths.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _ingestExternalPaths(widget.initialExternalPaths);
      });
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _artistController.dispose();
    _yearController.dispose();
    super.dispose();
  }

  Future<void> _ingestExternalPaths(List<String> paths) async {
    if (paths.isEmpty) return;
    setState(() {
      _isBusy = true;
      _statusMessage = null;
    });
    final builder = ref.read(customAlbumBuilderServiceProvider);
    final added = <CustomAlbumDraftTrack>[];
    final warnings = <String>[];

    for (final path in paths) {
      try {
        final draft = await builder.inspectExternalFile(path);
        added.add(draft);
      } catch (e) {
        warnings.add('${p.basename(path)}: $e');
      }
    }

    if (!mounted) return;
    setState(() {
      _tracks.addAll(added);
      _isBusy = false;
      if (warnings.isNotEmpty) {
        _statusMessage = warnings.first;
      }
    });
  }

  Future<void> _pickDownloadedTracks() async {
    final result = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      type: FileType.custom,
      allowedExtensions: kAllowedAudioExtensions.keys.toList(),
    );
    if (result == null) return;
    final paths = result.paths.whereType<String>().toList();
    await _ingestExternalPaths(paths);
  }

  Future<void> _openSplicer({String? initialAudioPath, int? replaceIndex}) async {
    final clips = await context.push<List<SplicedClipResult>>(
      BurnRoutes.audioSplicer,
      extra: AudioSplicerRouteArgs(
        initialFilePath: initialAudioPath,
        returnClipsToCaller: true,
      ),
    );
    if (clips == null || clips.isEmpty || !mounted) return;

    setState(() {
      final newDrafts = clips
          .map(
            (c) => CustomAlbumDraftTrack(
              sourceFilePath: c.filePath,
              title: c.title,
              customFileName: c.suggestedFileName,
              durationMs: c.durationMs,
              mimeType: c.mimeType,
            ),
          )
          .toList();
      if (replaceIndex != null &&
          replaceIndex >= 0 &&
          replaceIndex < _tracks.length) {
        _tracks.removeAt(replaceIndex);
        _tracks.insertAll(replaceIndex, newDrafts);
      } else {
        _tracks.addAll(newDrafts);
      }
    });
  }

  Future<void> _pickCoverArt() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.image,
      allowMultiple: false,
    );
    final path = result?.files.singleOrNull?.path;
    if (path != null && path.isNotEmpty && mounted) {
      setState(() => _coverPath = path);
    }
  }

  Future<void> _editDraftTrack(int index) async {
    final draft = _tracks[index];
    final titleCtrl = TextEditingController(text: draft.title);
    final fileCtrl = TextEditingController(
      text: p.basenameWithoutExtension(draft.customFileName),
    );
    final ext = p.extension(draft.customFileName).isEmpty
        ? p.extension(draft.sourceFilePath)
        : p.extension(draft.customFileName);

    final updated = await showDialog<CustomAlbumDraftTrack>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Edit Staged Track'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const Key('custom_draft_track_title_field'),
              controller: titleCtrl,
              decoration: const InputDecoration(labelText: 'Track Title'),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('custom_draft_track_filename_field'),
              controller: fileCtrl,
              decoration: InputDecoration(
                labelText: 'File Name',
                suffixText: ext,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('custom_draft_track_save_btn'),
            onPressed: () {
              final nextTitle = titleCtrl.text.trim().isEmpty
                  ? draft.title
                  : titleCtrl.text.trim();
              final nextStem = fileCtrl.text.trim().isEmpty
                  ? p.basenameWithoutExtension(draft.customFileName)
                  : fileCtrl.text.trim();
              Navigator.of(ctx).pop(
                draft.copyWith(
                  title: nextTitle,
                  customFileName: '$nextStem$ext',
                ),
              );
            },
            child: const Text('Apply'),
          ),
        ],
      ),
    );

    if (updated != null && mounted) {
      setState(() => _tracks[index] = updated);
    }
  }

  Future<void> _saveCustomAlbum() async {
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      setState(() => _statusMessage = 'Give your custom album a title first.');
      return;
    }
    if (_tracks.isEmpty) {
      setState(
        () => _statusMessage =
            'Add at least one downloaded or spliced audio track.',
      );
      return;
    }

    final yearRaw = _yearController.text.trim();
    int? parsedYear;
    if (yearRaw.isNotEmpty) {
      parsedYear = int.tryParse(yearRaw);
      if (parsedYear == null || parsedYear < 1900 || parsedYear > 2100) {
        setState(() => _statusMessage = 'Enter a valid 4-digit year or leave blank.');
        return;
      }
    }

    setState(() {
      _isBusy = true;
      _statusMessage = null;
    });

    try {
      final builder = ref.read(customAlbumBuilderServiceProvider);
      final album = await builder.createCustomAlbum(
        albumTitle: title,
        artistName: _artistController.text.trim(),
        releaseYear: parsedYear,
        coverImagePath: _coverPath,
        tracks: _tracks,
      );
      if (!mounted) return;
      context.go(BurnRoutes.albumDetail(album.id));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _statusMessage = 'Could not create custom album: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: BurnColors.cabinetBg,
      appBar: AppBar(
        title: const Text('NEW CUSTOM ALBUM'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton(
              key: const Key('custom_album_save_btn'),
              onPressed: _isBusy ? null : _saveCustomAlbum,
              child: _isBusy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Save Album'),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 36),
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: BurnColors.cabinetSurface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: BurnColors.cabinetBorder),
            ),
            child: Row(
              children: [
                GestureDetector(
                  onTap: _isBusy ? null : _pickCoverArt,
                  child: JewelCaseArt(
                    albumTitle: _titleController.text.isEmpty
                        ? 'Custom Mix'
                        : _titleController.text,
                    artistName: _artistController.text.isEmpty
                        ? 'Various'
                        : _artistController.text,
                    coverFile: _coverPath != null ? File(_coverPath!) : null,
                    isBurnedCd: true,
                    size: 92,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'BUILT FROM NEW DOWNLOADS',
                        style: BurnTextStyles.rackLabel,
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Formulate a fresh album from downloaded or spliced audio files. Use Playlists to mix tracks across existing library albums.',
                        style: TextStyle(
                          fontSize: 12,
                          color: BurnColors.textSecondary,
                          height: 1.35,
                        ),
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        key: const Key('custom_album_pick_cover_btn'),
                        onPressed: _isBusy ? null : _pickCoverArt,
                        icon: const Icon(Icons.image_outlined, size: 16),
                        label: Text(
                          _coverPath == null ? 'Add Cover Art' : 'Change Cover',
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            key: const Key('custom_album_title_field'),
            controller: _titleController,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Album Title',
              hintText: 'e.g. Late Night Downloads Vol. 1',
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: TextField(
                  key: const Key('custom_album_artist_field'),
                  controller: _artistController,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Artist Name (A–Z Shelf)',
                    hintText: 'e.g. Studio Sessions',
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  key: const Key('custom_album_year_field'),
                  controller: _yearController,
                  keyboardType: TextInputType.number,
                  maxLength: 4,
                  decoration: const InputDecoration(
                    labelText: 'Year',
                    counterText: '',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: FilledButton.tonalIcon(
                  key: const Key('custom_album_add_files_btn'),
                  onPressed: _isBusy ? null : _pickDownloadedTracks,
                  icon: const Icon(Icons.download_done_rounded, size: 18),
                  label: const Text('Add Downloaded Files'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  key: const Key('custom_album_open_splicer_btn'),
                  onPressed: _isBusy ? null : () => _openSplicer(),
                  icon: const Icon(Icons.content_cut_rounded, size: 18),
                  label: const Text('Splice Audio'),
                ),
              ),
            ],
          ),
          if (_statusMessage != null) ...[
            const SizedBox(height: 10),
            Text(
              _statusMessage!,
              style: const TextStyle(color: BurnColors.statusError, fontSize: 12.5),
            ),
          ],
          const SizedBox(height: 18),
          Text(
            'STAGED TRACKS (${_tracks.length}) • DRAG TO REORDER',
            style: BurnTextStyles.rackLabel,
          ),
          const SizedBox(height: 8),
          if (_tracks.isEmpty)
            Container(
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                color: BurnColors.cabinetSurface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: BurnColors.cabinetBorder),
              ),
              child: const Column(
                children: [
                  Icon(Icons.library_music_outlined,
                      size: 36, color: BurnColors.textMuted),
                  SizedBox(height: 8),
                  Text(
                    'No tracks staged yet',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  SizedBox(height: 4),
                  Text(
                    'Pick downloaded audio files from your phone or splice a recording into tracks above.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: BurnColors.textSecondary,
                    ),
                  ),
                ],
              ),
            )
          else
            ReorderableListView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _tracks.length,
              onReorderItem: (oldIndex, newIndex) {
                setState(() {
                  final item = _tracks.removeAt(oldIndex);
                  _tracks.insert(newIndex, item);
                });
              },
              itemBuilder: (context, index) {
                final t = _tracks[index];
                return Card(
                  key: ValueKey('${t.sourceFilePath}#$index'),
                  color: BurnColors.cabinetSurface,
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    leading: CircleAvatar(
                      radius: 15,
                      backgroundColor: BurnColors.laserAmberDim,
                      child: Text(
                        '${index + 1}',
                        style: const TextStyle(
                          color: BurnColors.laserAmber,
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    title: Text(
                      t.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text(
                      '${t.customFileName} • ${formatDuration(Duration(milliseconds: t.durationMs))}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: BurnColors.textSecondary,
                      ),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Splice / Trim',
                          icon: const Icon(Icons.content_cut_rounded, size: 18),
                          onPressed: _isBusy
                              ? null
                              : () => _openSplicer(
                                    initialAudioPath: t.sourceFilePath,
                                    replaceIndex: index,
                                  ),
                        ),
                        IconButton(
                          tooltip: 'Edit title & filename',
                          icon: const Icon(Icons.edit_outlined, size: 18),
                          onPressed: _isBusy ? null : () => _editDraftTrack(index),
                        ),
                        IconButton(
                          tooltip: 'Remove',
                          icon: const Icon(Icons.close_rounded,
                              size: 18, color: BurnColors.statusError),
                          onPressed: _isBusy
                              ? null
                              : () => setState(() => _tracks.removeAt(index)),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}
