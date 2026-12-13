import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../core/theme/theme.dart';

/// User choice for incoming duplicate `content_fingerprint` albums
/// (`docs/PRD.md` §4 Journey C, `docs/WORK_ORDERS.md` WO-4).
enum DuplicateAlbumChoice {
  keepBoth,
  replace,
  cancel,
}

/// Shows the tactile Duplicate Album confirmation dialog offering
/// **Keep Both**, **Replace Existing**, or **Cancel**.
Future<DuplicateAlbumChoice> showDuplicateAlbumDialog(
  BuildContext context, {
  required String albumTitle,
  required String artistName,
  required String senderName,
  int? trackCount,
}) async {
  unawaited(BurnHaptics.alert());
  final result = await showDialog<DuplicateAlbumChoice>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => DuplicateAlbumDialog(
      albumTitle: albumTitle,
      artistName: artistName,
      senderName: senderName,
      trackCount: trackCount,
      onSelected: (choice) => Navigator.of(ctx).pop(choice),
    ),
  );
  return result ?? DuplicateAlbumChoice.cancel;
}

/// Dialog widget (directly testable in widget tests) for duplicate-album handling.
class DuplicateAlbumDialog extends StatelessWidget {
  const DuplicateAlbumDialog({
    super.key,
    required this.albumTitle,
    required this.artistName,
    required this.senderName,
    required this.onSelected,
    this.trackCount,
  });

  final String albumTitle;
  final String artistName;
  final String senderName;
  final int? trackCount;
  final ValueChanged<DuplicateAlbumChoice> onSelected;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const Key('duplicate_album_dialog'),
      title: const Row(
        children: [
          Icon(
            Icons.library_music_rounded,
            color: BurnColors.statusWarning,
            size: 24,
          ),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              'Album Already on Shelf',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'You already have an identical copy of "$albumTitle" by $artistName'
            '${trackCount != null ? " ($trackCount tracks)" : ""}.',
            style: const TextStyle(
              fontSize: 14,
              height: 1.4,
              color: BurnColors.textPrimary,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            'How would you like to save this burned CD-R from $senderName?',
            style: const TextStyle(
              fontSize: 13,
              color: BurnColors.textSecondary,
            ),
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              key: const Key('duplicate_keep_both_btn'),
              onPressed: () {
                BurnHaptics.tap();
                onSelected(DuplicateAlbumChoice.keepBoth);
              },
              icon: const Icon(Icons.copy_all_rounded, size: 18),
              label: const Text('Keep Both'),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              key: const Key('duplicate_replace_btn'),
              style: OutlinedButton.styleFrom(
                foregroundColor: BurnColors.laserCyan,
                side: BorderSide(
                  color: BurnColors.laserCyan.withValues(alpha: 0.5),
                ),
              ),
              onPressed: () {
                BurnHaptics.tap();
                onSelected(DuplicateAlbumChoice.replace);
              },
              icon: const Icon(Icons.swap_horiz_rounded, size: 18),
              label: const Text('Replace Existing'),
            ),
          ),
          const SizedBox(height: 6),
          SizedBox(
            width: double.infinity,
            child: TextButton(
              key: const Key('duplicate_cancel_btn'),
              style: TextButton.styleFrom(
                foregroundColor: BurnColors.textSecondary,
              ),
              onPressed: () {
                BurnHaptics.tap();
                onSelected(DuplicateAlbumChoice.cancel);
              },
              child: const Text('Cancel'),
            ),
          ),
        ],
      ),
    );
  }
}
