import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../../core/models/library_models.dart';
import '../../../core/models/sort_key_normalizer.dart';
import '../../../core/theme/theme.dart';

/// Universal modal sheet for editing any track's metadata (`title`, `discNumber`,
/// `trackNumber`) and sanitized on-disk filename (`newFileName`).
class TrackEditorSheet extends StatefulWidget {
  const TrackEditorSheet({
    super.key,
    required this.track,
    required this.onSave,
  });

  final Track track;
  final Future<void> Function(TrackMetadataUpdate update) onSave;

  @override
  State<TrackEditorSheet> createState() => _TrackEditorSheetState();
}

class _TrackEditorSheetState extends State<TrackEditorSheet> {
  late final TextEditingController _titleController;
  late final TextEditingController _fileNameController;
  late final TextEditingController _discController;
  late final TextEditingController _trackNumberController;
  late final String _lockedExtension;

  bool _isSaving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.track.title);
    final base = p.posix.basename(widget.track.filePath);
    final ext = p.posix.extension(base);
    _lockedExtension = ext.isEmpty ? '.mp3' : ext;
    _fileNameController = TextEditingController(
      text: p.posix.basenameWithoutExtension(base),
    );
    _discController = TextEditingController(text: '${widget.track.discNumber}');
    _trackNumberController =
        TextEditingController(text: '${widget.track.trackNumber}');
  }

  @override
  void dispose() {
    _titleController.dispose();
    _fileNameController.dispose();
    _discController.dispose();
    _trackNumberController.dispose();
    super.dispose();
  }

  String _previewSanitizedName(String raw) {
    final folded = foldLatinDiacritics(raw.trim()).toLowerCase();
    var slug = folded
        .replaceAll(RegExp(r'[^a-z0-9_-]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    if (slug.length > 64) {
      slug = slug.substring(0, 64).replaceAll(RegExp(r'_+$'), '');
    }
    if (slug.isEmpty) slug = 'track';
    return '$slug$_lockedExtension';
  }

  Future<void> _submit() async {
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      setState(() => _error = 'Track title is required.');
      return;
    }

    final fileStem = _fileNameController.text.trim();
    if (fileStem.contains('..') ||
        fileStem.contains('/') ||
        fileStem.contains(r'\')) {
      setState(() => _error = 'Filename cannot contain "/" or "..".');
      return;
    }

    final disc = int.tryParse(_discController.text.trim()) ?? 1;
    final trackNum = int.tryParse(_trackNumberController.text.trim()) ?? 1;

    setState(() {
      _isSaving = true;
      _error = null;
    });

    try {
      await widget.onSave(
        TrackMetadataUpdate(
          trackId: widget.track.id,
          title: title,
          discNumber: disc.clamp(1, 99),
          trackNumber: trackNum.clamp(1, 999),
          newFileName: fileStem.isEmpty ? null : fileStem,
        ),
      );
      if (mounted && Navigator.of(context).canPop()) {
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _error = 'Failed to update track: $e';
        });
      }
    }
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
            const Text('EDIT TRACK & FILENAME', style: BurnTextStyles.rackLabel),
            const SizedBox(height: BurnSpace.s050),
            Text(
              'Track Metadata & Disk Name',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: BurnSpace.s300),
            TextField(
              key: const Key('track_editor_title_field'),
              controller: _titleController,
              decoration: const InputDecoration(labelText: 'Track Title'),
            ),
            const SizedBox(height: BurnSpace.s200),
            TextField(
              key: const Key('track_editor_filename_field'),
              controller: _fileNameController,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: 'File Name on Disk',
                suffixText: _lockedExtension,
              ),
            ),
            const SizedBox(height: BurnSpace.s100),
            Text(
              'Saved as: ${_previewSanitizedName(_fileNameController.text)}',
              key: const Key('track_editor_filename_preview'),
              style: BurnTextStyles.deckReadoutMuted.copyWith(
                color: BurnColors.laserCyan.withValues(alpha: 0.85),
              ),
            ),
            const SizedBox(height: BurnSpace.s200),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('track_editor_disc_field'),
                    controller: _discController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Disc #'),
                  ),
                ),
                const SizedBox(width: BurnSpace.s150),
                Expanded(
                  child: TextField(
                    key: const Key('track_editor_number_field'),
                    controller: _trackNumberController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Track #'),
                  ),
                ),
              ],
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
                key: const Key('track_editor_save_btn'),
                onPressed: _isSaving ? null : _submit,
                child: _isSaving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Save Track & Rename File'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
