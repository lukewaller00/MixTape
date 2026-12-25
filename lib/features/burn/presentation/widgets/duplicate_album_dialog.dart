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
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: BurnLayout.dialogMaxWidth),
      child: AlertDialog(
        key: const Key('duplicate_album_dialog'),
        titlePadding: const EdgeInsets.fromLTRB(
          BurnSpace.s300,
          BurnSpace.s300,
          BurnSpace.s300,
          0,
        ),
        contentPadding: const EdgeInsets.fromLTRB(
          BurnSpace.s300,
          BurnSpace.s200,
          BurnSpace.s300,
          BurnSpace.s300,
        ),
        title: Row(
          children: [
            const Icon(
              Icons.library_music_rounded,
              color: BurnColors.statusWarning,
              size: 24,
            ),
            const SizedBox(width: BurnSpace.s150),
            Expanded(
              child: Text(
                'Album Already on Shelf',
                style: Theme.of(context).textTheme.titleLarge,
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
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    height: 1.45,
                  ),
            ),
            const SizedBox(height: BurnSpace.s100),
            Text(
              'How would you like to save this burned CD-R from $senderName?',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: BurnColors.textSecondary,
                  ),
            ),
            const SizedBox(height: BurnSpace.s300),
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
            const SizedBox(height: BurnSpace.s100),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: const Key('duplicate_replace_btn'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: BurnColors.laserCyan,
                  side: BorderSide(
                    color: BurnColors.laserCyan.withValues(alpha: 0.45),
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
            const SizedBox(height: BurnSpace.s100),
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
      ),
    );
  }
}
