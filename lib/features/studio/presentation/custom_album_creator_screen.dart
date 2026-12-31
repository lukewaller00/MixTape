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
    final result = Platform.isAndroid
        ? await FilePicker.platform.pickFiles(
            allowMultiple: true,
            type: FileType.audio,
          )
        : await FilePicker.platform.pickFiles(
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
    final pageMargin = BurnBreakpoints.pageMargin(context);
    final bottomSafe = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      backgroundColor: BurnColors.cabinetBg,
      appBar: AppBar(
        title: Text(
          'NEW CUSTOM ALBUM',
          style: BurnTextStyles.rackLabel.copyWith(
            fontSize: 12,
            color: BurnColors.textPrimary,
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: BurnSpace.s150),
            child: FilledButton(
              key: const Key('custom_album_save_btn'),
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
      body: Center(
        child: ConstrainedBox(
          constraints:
              const BoxConstraints(maxWidth: BurnLayout.readingMaxWidth),
          child: ListView(
            padding: EdgeInsets.fromLTRB(
              pageMargin,
              BurnSpace.s150,
              pageMargin,
              BurnSpace.s400 + bottomSafe,
            ),
            children: [
              // Borderless tonal cover & intro card (no erroneous CD-R stamp)
              Container(
                padding: const EdgeInsets.all(BurnSpace.s200),
                decoration: BoxDecoration(
                  color: BurnColors.cabinetSurface,
                  borderRadius: BorderRadius.circular(BurnRadius.md),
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
                        isBurnedCd: false,
                        size: 88,
                        borderRadius: BurnRadius.sm,
                      ),
                    ),
                    const SizedBox(width: BurnSpace.s200),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'CUSTOM ALBUM',
                            style: BurnTextStyles.rackLabel.copyWith(
                              color: BurnColors.cdPrismViolet,
                            ),
                          ),
                          const SizedBox(height: BurnSpace.s050),
                          Text(
                            'Build a fresh album from downloaded or spliced audio files. Use Playlists for existing songs.',
                            style:
                                Theme.of(context).textTheme.bodySmall?.copyWith(
                                      height: 1.4,
                                    ),
                          ),
                          const SizedBox(height: BurnSpace.s150),
                          OutlinedButton.icon(
                            key: const Key('custom_album_pick_cover_btn'),
                            onPressed: _isBusy ? null : _pickCoverArt,
                            icon: const Icon(Icons.image_outlined, size: 16),
                            label: Text(
                              _coverPath == null
                                  ? 'Add Cover Art'
                                  : 'Change Cover',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: BurnSpace.s200),
              TextField(
                key: const Key('custom_album_title_field'),
                controller: _titleController,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Album Title',
                  hintText: 'e.g. Late Night Downloads Vol. 1',
                ),
              ),
              const SizedBox(height: BurnSpace.s150),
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
                  const SizedBox(width: BurnSpace.s150),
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
              const SizedBox(height: BurnSpace.s200),
              // Equal-height single-line tonal + outlined track intake actions
              Row(
                children: [
                  Expanded(
                    child: FilledButton.tonalIcon(
                      key: const Key('custom_album_add_files_btn'),
                      onPressed: _isBusy ? null : _pickDownloadedTracks,
                      icon: const Icon(Icons.download_done_rounded, size: 18),
                      label: const Text(
                        'Add Files',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  const SizedBox(width: BurnSpace.s150),
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const Key('custom_album_open_splicer_btn'),
                      onPressed: _isBusy ? null : () => _openSplicer(),
                      icon: const Icon(Icons.content_cut_rounded, size: 18),
                      label: const Text(
                        'Splice Audio',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
              if (_statusMessage != null) ...[
                const SizedBox(height: BurnSpace.s150),
                Text(
                  _statusMessage!,
                  style: const TextStyle(
                    color: BurnColors.statusError,
                    fontSize: 12,
                  ),
                ),
              ],
              const SizedBox(height: BurnSpace.s300),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'STAGED TRACKS (${_tracks.length})',
                    style: BurnTextStyles.rackLabel,
                  ),
                  Text(
                    'Drag to reorder',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: BurnColors.textMuted,
                        ),
                  ),
                ],
              ),
              const SizedBox(height: BurnSpace.s100),
              if (_tracks.isEmpty)
                Container(
                  padding: const EdgeInsets.all(BurnSpace.s300),
                  decoration: BoxDecoration(
                    color: BurnColors.cabinetSurface,
                    borderRadius: BorderRadius.circular(BurnRadius.md),
                    border: Border.all(color: BurnColors.cabinetHairline),
                  ),
                  child: Column(
                    children: [
                      const Icon(
                        Icons.library_music_outlined,
                        size: 36,
                        color: BurnColors.textMuted,
                      ),
                      const SizedBox(height: BurnSpace.s100),
                      Text(
                        'No tracks staged yet',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: BurnSpace.s050),
                      Text(
                        'Pick downloaded audio files from your phone or splice a recording into tracks above.',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall,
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
                    return Padding(
                      key: ValueKey('${t.sourceFilePath}#$index'),
                      padding: const EdgeInsets.only(bottom: BurnSpace.s100),
                      child: Material(
                        color: BurnColors.cabinetSurface,
                        borderRadius: BorderRadius.circular(BurnRadius.sm),
                        clipBehavior: Clip.antiAlias,
                        child: ListTile(
                        minVerticalPadding: BurnSpace.s100,
                        contentPadding: const EdgeInsets.only(
                          left: BurnSpace.s150,
                          right: BurnSpace.s050,
                        ),
                        leading: SizedBox(
                          width: 24,
                          child: Center(
                            child: Text(
                              '${index + 1}'.padLeft(2, '0'),
                              style: BurnTextStyles.deckReadoutMuted,
                            ),
                          ),
                        ),
                        title: Text(
                          t.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          '${t.customFileName} · ${formatDuration(Duration(milliseconds: t.durationMs))}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            PopupMenuButton<String>(
                              constraints: const BoxConstraints(
                                minWidth: BurnTouch.minTarget,
                                minHeight: BurnTouch.minTarget,
                              ),
                              enabled: !_isBusy,
                              icon: const Icon(
                                Icons.more_vert_rounded,
                                size: 20,
                                color: BurnColors.textSecondary,
                              ),
                              onSelected: (choice) {
                                if (choice == 'splice') {
                                  _openSplicer(
                                    initialAudioPath: t.sourceFilePath,
                                    replaceIndex: index,
                                  );
                                } else if (choice == 'edit') {
                                  _editDraftTrack(index);
                                } else if (choice == 'remove') {
                                  setState(() => _tracks.removeAt(index));
                                }
                              },
                              itemBuilder: (_) => const [
                                PopupMenuItem(
                                  value: 'splice',
                                  child: Text('Splice / Trim'),
                                ),
                                PopupMenuItem(
                                  value: 'edit',
                                  child: Text('Edit Title & Filename'),
                                ),
                                PopupMenuItem(
                                  value: 'remove',
                                  child: Text(
                                    'Remove',
                                    style:
                                        TextStyle(color: BurnColors.statusError),
                                  ),
                                ),
                              ],
                            ),
                            ReorderableDragStartListener(
                              index: index,
                              child: const Padding(
                                padding: EdgeInsets.only(right: BurnSpace.s100),
                                child: Icon(
                                  Icons.drag_handle_rounded,
                                  size: 20,
                                  color: BurnColors.textMuted,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      ),
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }
}
