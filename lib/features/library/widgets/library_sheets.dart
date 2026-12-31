import 'dart:io';

import 'package:flutter/material.dart';

import '../../../core/models/library_models.dart';
import '../../../core/theme/theme.dart';

/// Bottom sheet for local-first BurnDrop preferences (`docs/PRD.md` §3):
/// - Ignore leading "The " in A–Z artist sorting
/// - Device Display Name (written as `burned_from_name`)
/// - Toggleable CD Burn SFX
/// - Load / Remove Sample Albums
class LibrarySettingsSheet extends StatefulWidget {
  const LibrarySettingsSheet({
    super.key,
    required this.settings,
    required this.hasSampleAlbums,
    required this.isBusySamples,
    required this.onToggleIgnoreLeadingThe,
    required this.onSaveDeviceName,
    required this.onToggleBurnSfx,
    required this.onLoadSampleAlbums,
    required this.onRemoveSampleAlbums,
  });

  final AppSettings settings;
  final bool hasSampleAlbums;
  final bool isBusySamples;
  final ValueChanged<bool> onToggleIgnoreLeadingThe;
  final ValueChanged<String> onSaveDeviceName;
  final ValueChanged<bool> onToggleBurnSfx;
  final VoidCallback onLoadSampleAlbums;
  final VoidCallback onRemoveSampleAlbums;

  @override
  State<LibrarySettingsSheet> createState() => _LibrarySettingsSheetState();
}

class _LibrarySettingsSheetState extends State<LibrarySettingsSheet> {
  late final TextEditingController _nameController;
  late bool _ignoreThe;
  late bool _burnSfx;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.settings.deviceDisplayName);
    _ignoreThe = widget.settings.ignoreLeadingThe;
    _burnSfx = widget.settings.burnSfxEnabled;
  }

  @override
  void didUpdateWidget(covariant LibrarySettingsSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.settings.ignoreLeadingThe != widget.settings.ignoreLeadingThe) {
      _ignoreThe = widget.settings.ignoreLeadingThe;
    }
    if (oldWidget.settings.burnSfxEnabled != widget.settings.burnSfxEnabled) {
      _burnSfx = widget.settings.burnSfxEnabled;
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  bool _commitName() {
    final trimmed = _nameController.text.trim();
    if (trimmed.isNotEmpty) {
      widget.onSaveDeviceName(trimmed);
      return true;
    }
    return false;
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
            const Text('STEREO DECK SETTINGS', style: BurnTextStyles.rackLabel),
            const SizedBox(height: BurnSpace.s075),
            Text(
              'Local Preferences',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: BurnSpace.s250),
            // Device Display Name with helper caption below row so Save aligns cleanly
            Text(
              'Device Display Name',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: BurnColors.textSecondary,
                  ),
            ),
            const SizedBox(height: BurnSpace.s100),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('settings_device_name_field'),
                    controller: _nameController,
                    maxLength: 40,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _commitName(),
                    decoration: const InputDecoration(
                      counterText: '',
                      hintText: 'e.g. Maya\'s Pixel',
                    ),
                  ),
                ),
                const SizedBox(width: BurnSpace.s150),
                OutlinedButton(
                  key: const Key('settings_save_name_btn'),
                  onPressed: () {
                    BurnHaptics.tap();
                    if (_commitName()) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Device name updated')),
                      );
                    }
                  },
                  child: const Text('Save'),
                ),
              ],
            ),
            const SizedBox(height: BurnSpace.s075),
            Text(
              'Shown on friend-burned CD-Rs ("Burned from …")',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: BurnColors.textMuted,
                  ),
            ),
            const SizedBox(height: BurnSpace.s300),
            SwitchListTile(
              key: const Key('settings_ignore_the_switch'),
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Ignore leading "The"',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                'Sort "The Midnight Press" under M instead of T',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              value: _ignoreThe,
              onChanged: (val) {
                BurnHaptics.tap();
                setState(() => _ignoreThe = val);
                widget.onToggleIgnoreLeadingThe(val);
              },
            ),
            SwitchListTile(
              key: const Key('settings_burn_sfx_switch'),
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'CD Burn Sound Effects',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                'Play subtle mechanical spin-up & burn-complete cues',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              value: _burnSfx,
              onChanged: (val) {
                BurnHaptics.tap();
                setState(() => _burnSfx = val);
                widget.onToggleBurnSfx(val);
              },
            ),
            const SizedBox(height: BurnSpace.s300),
            const Text('DEMO & TESTABILITY', style: BurnTextStyles.rackLabel),
            const SizedBox(height: BurnSpace.s150),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('settings_load_samples_btn'),
                    onPressed: widget.isBusySamples
                        ? null
                        : () {
                            BurnHaptics.tap();
                            widget.onLoadSampleAlbums();
                          },
                    icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                    label: const Text('Load Sample Albums'),
                  ),
                ),
                if (widget.hasSampleAlbums) ...[
                  const SizedBox(width: BurnSpace.s150),
                  OutlinedButton(
                    key: const Key('settings_remove_samples_btn'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: BurnColors.statusError,
                      side: BorderSide(
                        color: BurnColors.statusError.withValues(alpha: 0.45),
                      ),
                    ),
                    onPressed: widget.isBusySamples
                        ? null
                        : () {
                            BurnHaptics.tap();
                            widget.onRemoveSampleAlbums();
                          },
                    child: const Text('Remove'),
                  ),
                ],
              ],
            ),
            const SizedBox(height: BurnSpace.s200),
            Text(
              'BurnDrop is 100% local-first with zero accounts or telemetry. Only DRM-free personal audio files are supported.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: BurnColors.textMuted,
                    height: 1.4,
                  ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Modal action sheet triggered by the Library header "Import" button.
class ImportMusicSheet extends StatelessWidget {
  const ImportMusicSheet({
    super.key,
    required this.onImportFolder,
    required this.onImportAudioFiles,
    required this.onImportZip,
    required this.onLoadSampleAlbums,
    this.onCreateCustomAlbum,
    this.onOpenAudioSplicer,
  });

  final VoidCallback onImportFolder;
  final VoidCallback onImportAudioFiles;
  final VoidCallback onImportZip;
  final VoidCallback onLoadSampleAlbums;
  final VoidCallback? onCreateCustomAlbum;
  final VoidCallback? onOpenAudioSplicer;

  @override
  Widget build(BuildContext context) {
    final hasStudioGroup =
        onCreateCustomAlbum != null || onOpenAudioSplicer != null;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        BurnSpace.s250,
        0,
        BurnSpace.s250,
        BurnLayout.modalBottomPadding(context),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('ADD TO CD SHELF', style: BurnTextStyles.rackLabel),
            const SizedBox(height: BurnSpace.s075),
            Text(
              'Import or Formulate Album',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: BurnSpace.s050),
            Text(
              'Supports MP3, M4A/AAC, FLAC, ALAC, and WAV from local storage.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontSize: 13,
                  ),
            ),
            if (hasStudioGroup) ...[
              const SizedBox(height: BurnSpace.s250),
              Text(
                'CREATE & EDIT',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: BurnColors.textMuted,
                    ),
              ),
              const SizedBox(height: BurnSpace.s075),
              if (onCreateCustomAlbum != null)
                _ImportOptionTile(
                  key: const Key('import_custom_album_tile'),
                  icon: Icons.album_rounded,
                  accent: BurnColors.laserCyan,
                  title: 'Create Custom Album',
                  subtitle:
                      'Formulate a new album from downloaded or spliced tracks',
                  onTap: () {
                    Navigator.of(context).pop();
                    onCreateCustomAlbum!();
                  },
                ),
              if (onOpenAudioSplicer != null)
                _ImportOptionTile(
                  key: const Key('import_splicer_tile'),
                  icon: Icons.content_cut_rounded,
                  accent: BurnColors.cdPrismViolet,
                  title: 'Audio Splicer & FX Studio',
                  subtitle:
                      'Trim, split, fade, boost gain, and convert to M4A or WAV',
                  onTap: () {
                    Navigator.of(context).pop();
                    onOpenAudioSplicer!();
                  },
                ),
            ],
            const SizedBox(height: BurnSpace.s250),
            Text(
              'IMPORT LOCAL MEDIA',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: BurnColors.textMuted,
                  ),
            ),
            const SizedBox(height: BurnSpace.s075),
            _ImportOptionTile(
              key: const Key('import_folder_tile'),
              icon: Icons.create_new_folder_rounded,
              accent: BurnColors.laserAmber,
              title: 'Import Album Folder',
              subtitle:
                  'Select a folder containing an album\'s tracks & cover art',
              onTap: () {
                Navigator.of(context).pop();
                onImportFolder();
              },
            ),
            _ImportOptionTile(
              key: const Key('import_files_tile'),
              icon: Icons.audio_file_rounded,
              accent: BurnColors.laserCyan,
              title: 'Import Audio Files',
              subtitle: 'Pick individual MP3, FLAC, WAV, or M4A tracks',
              onTap: () {
                Navigator.of(context).pop();
                onImportAudioFiles();
              },
            ),
            _ImportOptionTile(
              key: const Key('import_zip_tile'),
              icon: Icons.folder_zip_rounded,
              accent: BurnColors.cdPrismViolet,
              title: 'Import Bandcamp / Album ZIP',
              subtitle: 'Unpack and index a .zip download automatically',
              onTap: () {
                Navigator.of(context).pop();
                onImportZip();
              },
            ),
            _ImportOptionTile(
              key: const Key('import_samples_tile'),
              icon: Icons.auto_awesome_rounded,
              accent: BurnColors.statusSuccess,
              title: 'Load 4 Playable Sample Albums',
              subtitle:
                  'Generates local WAV tracks + art for instant demo & burn tests',
              onTap: () {
                Navigator.of(context).pop();
                onLoadSampleAlbums();
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _ImportOptionTile extends StatelessWidget {
  const _ImportOptionTile({
    super.key,
    required this.icon,
    required this.accent,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color accent;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(BurnRadius.sm),
      onTap: () {
        BurnHaptics.tap();
        onTap();
      },
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: BurnSpace.s050,
            vertical: BurnSpace.s100,
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(BurnRadius.sm),
                ),
                child: Icon(icon, color: accent, size: 20),
              ),
              const SizedBox(width: BurnSpace.s200),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: BurnSpace.s025),
                    Text(
                      subtitle,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const Icon(
                Icons.chevron_right_rounded,
                color: BurnColors.textMuted,
                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Long-press context menu sheet for an album card on the A–Z CD Shelf.
class AlbumContextMenuSheet extends StatelessWidget {
  const AlbumContextMenuSheet({
    super.key,
    required this.album,
    required this.onEditAlbum,
    required this.onBurnAlbum,
    this.coverFile,
    this.onDownloadLyrics,
    this.onPlayAlbum,
    this.onDeleteAlbum,
  });

  final Album album;
  final File? coverFile;
  final VoidCallback onEditAlbum;
  final VoidCallback onBurnAlbum;
  final VoidCallback? onDownloadLyrics;
  final VoidCallback? onPlayAlbum;
  final VoidCallback? onDeleteAlbum;

  @override
  Widget build(BuildContext context) {
    final subtitleParts = <String>[
      album.artistName,
      '${album.trackCount} ${album.trackCount == 1 ? 'track' : 'tracks'}',
      if (album.totalBytes > 0) formatBytes(album.totalBytes),
    ];

    return Padding(
      padding: EdgeInsets.fromLTRB(
        BurnSpace.s250,
        BurnSpace.s050,
        BurnSpace.s250,
        BurnLayout.modalBottomPadding(context),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                JewelCaseArt(
                  albumTitle: album.title,
                  artistName: album.artistName,
                  coverFile: coverFile,
                  isBurnedCd: album.isBurnedCd,
                  size: 52,
                  borderRadius: BurnRadius.sm,
                ),
                const SizedBox(width: BurnSpace.s150),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        album.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: BurnSpace.s025),
                      Text(
                        subtitleParts.join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: BurnSpace.s200),
            _ContextActionTile(
              key: const Key('album_context_edit_btn'),
              icon: Icons.edit_outlined,
              iconColor: BurnColors.textPrimary,
              title: 'Edit Album',
              subtitle: 'Title, artist, year & cover art',
              onTap: () {
                Navigator.of(context).pop();
                onEditAlbum();
              },
            ),
            _ContextActionTile(
              key: const Key('album_context_burn_btn'),
              icon: Icons.album_rounded,
              iconColor: BurnColors.laserAmber,
              title: 'Burn / Send Copy',
              subtitle: 'Send head-to-head or via QR Burn Code',
              onTap: () {
                Navigator.of(context).pop();
                onBurnAlbum();
              },
            ),
            if (onDownloadLyrics != null)
              _ContextActionTile(
                key: const Key('album_context_lyrics_btn'),
                icon: Icons.lyrics_outlined,
                iconColor: BurnColors.laserCyan,
                title: 'Download Album Lyrics',
                subtitle: 'Fetch synced lyrics for all tracks',
                onTap: () {
                  Navigator.of(context).pop();
                  onDownloadLyrics!();
                },
              ),
            if (onPlayAlbum != null)
              _ContextActionTile(
                key: const Key('album_context_play_btn'),
                icon: Icons.play_arrow_rounded,
                iconColor: BurnColors.textPrimary,
                title: 'Play Album',
                onTap: () {
                  Navigator.of(context).pop();
                  onPlayAlbum!();
                },
              ),
            if (onDeleteAlbum != null) ...[
              const SizedBox(height: BurnSpace.s050),
              _ContextActionTile(
                key: const Key('album_context_delete_btn'),
                icon: Icons.delete_outline_rounded,
                iconColor: BurnColors.statusError,
                title: 'Delete Album',
                titleColor: BurnColors.statusError,
                onTap: () {
                  Navigator.of(context).pop();
                  onDeleteAlbum!();
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ContextActionTile extends StatelessWidget {
  const _ContextActionTile({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.title,
    this.subtitle,
    this.titleColor,
    required this.onTap,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final String? subtitle;
  final Color? titleColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: BurnSpace.s050),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(BurnRadius.sm),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          minVerticalPadding: BurnSpace.s100,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: BurnSpace.s100,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(BurnRadius.sm),
          ),
          leading: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: iconColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(BurnRadius.sm),
            ),
            child: Icon(icon, color: iconColor, size: 20),
          ),
          title: Text(
            title,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: titleColor ?? BurnColors.textPrimary,
            ),
          ),
          subtitle: subtitle == null
              ? null
              : Text(subtitle!, style: Theme.of(context).textTheme.bodySmall),
          onTap: () {
            BurnHaptics.tap();
            onTap();
          },
        ),
      ),
    );
  }
}
