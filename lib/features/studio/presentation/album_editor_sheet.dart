import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../../core/models/library_models.dart';
import '../../../core/theme/theme.dart';

/// Universal modal sheet for editing any album's metadata (`title`, `artistName`,
/// `releaseYear`, and cover art) — works identically on imported, burned CD-R,
/// and custom albums.
class AlbumEditorSheet extends StatefulWidget {
  const AlbumEditorSheet({
    super.key,
    required this.detail,
    required this.onSave,
    this.existingCoverFile,
  });

  final AlbumDetail detail;
  final File? existingCoverFile;
  final Future<void> Function(AlbumMetadataUpdate update) onSave;

  @override
  State<AlbumEditorSheet> createState() => _AlbumEditorSheetState();
}

class _AlbumEditorSheetState extends State<AlbumEditorSheet> {
  late final TextEditingController _titleController;
  late final TextEditingController _artistController;
  late final TextEditingController _yearController;

  String? _newCoverPath;
  bool _clearCover = false;
  bool _isSaving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.detail.album.title);
    _artistController = TextEditingController(text: widget.detail.artist.name);
    _yearController = TextEditingController(
      text: widget.detail.album.releaseYear?.toString() ?? '',
    );
  }

  @override
  void dispose() {
    _titleController.dispose();
    _artistController.dispose();
    _yearController.dispose();
    super.dispose();
  }

  Future<void> _pickCoverImage() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.image,
        allowMultiple: false,
      );
      final path = result?.files.singleOrNull?.path;
      if (path != null && path.isNotEmpty) {
        setState(() {
          _newCoverPath = path;
          _clearCover = false;
          _error = null;
        });
      }
    } catch (e) {
      setState(() => _error = 'Could not pick cover image: $e');
    }
  }

  Future<void> _submit() async {
    final title = _titleController.text.trim();
    final artist = _artistController.text.trim();
    if (title.isEmpty) {
      setState(() => _error = 'Album title is required.');
      return;
    }

    final yearRaw = _yearController.text.trim();
    int? parsedYear;
    if (yearRaw.isNotEmpty) {
      parsedYear = int.tryParse(yearRaw);
      if (parsedYear == null || parsedYear < 1900 || parsedYear > 2100) {
        setState(() => _error = 'Enter a valid 4-digit year (1900–2100) or leave blank.');
        return;
      }
    }

    setState(() {
      _isSaving = true;
      _error = null;
    });

    try {
      await widget.onSave(
        AlbumMetadataUpdate(
          albumId: widget.detail.album.id,
          title: title,
          artistName: artist.isEmpty ? 'Unknown Artist' : artist,
          releaseYear: parsedYear,
          clearReleaseYear: yearRaw.isEmpty,
          newCoverSourcePath: _newCoverPath,
          clearCover: _clearCover,
        ),
      );
      if (mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _error = 'Failed to save album metadata: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final previewFile = _clearCover
        ? null
        : (_newCoverPath != null ? File(_newCoverPath!) : widget.existingCoverFile);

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
            const Text('EDIT ALBUM METADATA', style: BurnTextStyles.rackLabel),
            const SizedBox(height: BurnSpace.s075),
            Text(
              'Album & Cover Details',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: BurnSpace.s200),
            Row(
              children: [
                JewelCaseArt(
                  albumTitle: _titleController.text.isEmpty
                      ? widget.detail.album.title
                      : _titleController.text,
                  artistName: _artistController.text.isEmpty
                      ? widget.detail.artist.name
                      : _artistController.text,
                  coverFile: previewFile,
                  isBurnedCd: widget.detail.album.isBurnedCd,
                  size: 88,
                  borderRadius: BurnRadius.sm,
                ),
                const SizedBox(width: BurnSpace.s200),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      OutlinedButton.icon(
                        key: const Key('album_editor_pick_cover_btn'),
                        onPressed: _isSaving ? null : _pickCoverImage,
                        icon: const Icon(Icons.image_outlined, size: 18),
                        label: const Text('Change Cover Art'),
                      ),
                      if (previewFile != null) ...[
                        const SizedBox(height: BurnSpace.s050),
                        TextButton(
                          key: const Key('album_editor_clear_cover_btn'),
                          onPressed: _isSaving
                              ? null
                              : () => setState(() {
                                    _newCoverPath = null;
                                    _clearCover = true;
                                  }),
                          child: const Text(
                            'Remove Cover',
                            style: TextStyle(color: BurnColors.textSecondary),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: BurnSpace.s300),
            TextField(
              key: const Key('album_editor_title_field'),
              controller: _titleController,
              decoration: const InputDecoration(
                labelText: 'Album Title',
                hintText: 'Enter album title',
              ),
              textInputAction: TextInputAction.next,
            ),
            const SizedBox(height: BurnSpace.s200),
            TextField(
              key: const Key('album_editor_artist_field'),
              controller: _artistController,
              decoration: const InputDecoration(
                labelText: 'Artist Name',
                helperText: 'Updates A–Z CD Shelf position automatically',
              ),
              textInputAction: TextInputAction.next,
            ),
            // Extra gap so Artist Name helperText never crowds Release Year label
            const SizedBox(height: BurnSpace.s250),
            TextField(
              key: const Key('album_editor_year_field'),
              controller: _yearController,
              keyboardType: TextInputType.number,
              maxLength: 4,
              decoration: const InputDecoration(
                labelText: 'Release Year (optional)',
                counterText: '',
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: BurnSpace.s100),
              Text(
                _error!,
                style: const TextStyle(
                  color: BurnColors.statusError,
                  fontSize: 12,
                ),
              ),
            ],
            const SizedBox(height: BurnSpace.s300),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: const Key('album_editor_save_btn'),
                onPressed: _isSaving ? null : _submit,
                child: _isSaving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Save Album Changes'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
