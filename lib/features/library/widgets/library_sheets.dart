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
        left: 20,
        right: 20,
        bottom: MediaQuery.viewInsetsOf(context).bottom + 24,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('STEREO DECK SETTINGS', style: BurnTextStyles.rackLabel),
            const SizedBox(height: 6),
            const Text(
              'Local Preferences',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 18),
            // Device Display Name
            const Text(
              'Device Display Name',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: BurnColors.textSecondary,
              ),
            ),
            const SizedBox(height: 6),
            Row(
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
                      helperText: 'Shown on friend-burned CD-Rs ("Burned from …")',
                    ),
                  ),
                ),
                const SizedBox(width: 10),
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
            const SizedBox(height: 16),
            const Divider(),
            SwitchListTile(
              key: const Key('settings_ignore_the_switch'),
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Ignore leading "The"',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: const Text(
                'Sort "The Midnight Press" under M instead of T',
                style: TextStyle(color: BurnColors.textSecondary, fontSize: 12.5),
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
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: const Text(
                'Play subtle mechanical spin-up & burn-complete cues',
                style: TextStyle(color: BurnColors.textSecondary, fontSize: 12.5),
              ),
              value: _burnSfx,
              onChanged: (val) {
                BurnHaptics.tap();
                setState(() => _burnSfx = val);
                widget.onToggleBurnSfx(val);
              },
            ),
            const Divider(),
            const SizedBox(height: 14),
            const Text('DEMO & TESTABILITY', style: BurnTextStyles.rackLabel),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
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
                  const SizedBox(width: 10),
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
            const SizedBox(height: 12),
            const Text(
              'BurnDrop is 100% local-first with zero accounts or telemetry. Only DRM-free personal audio files are supported.',
              style: TextStyle(
                fontSize: 11.5,
                height: 1.4,
                color: BurnColors.textMuted,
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
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('ADD TO CD SHELF', style: BurnTextStyles.rackLabel),
            const SizedBox(height: 6),
            const Text(
              'Import or Formulate Album',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            const Text(
              'Supports MP3, M4A/AAC, FLAC, ALAC, and WAV from local storage.',
              style: TextStyle(fontSize: 13, color: BurnColors.textSecondary),
            ),
            const SizedBox(height: 16),
            if (onCreateCustomAlbum != null) ...[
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
              const SizedBox(height: 10),
            ],
            if (onOpenAudioSplicer != null) ...[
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
              const SizedBox(height: 10),
            ],
          _ImportOptionTile(
            key: const Key('import_folder_tile'),
            icon: Icons.create_new_folder_rounded,
            accent: BurnColors.laserAmber,
            title: 'Import Album Folder',
            subtitle: 'Select a folder containing an album\'s tracks & cover art',
            onTap: () {
              Navigator.of(context).pop();
              onImportFolder();
            },
          ),
          const SizedBox(height: 10),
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
          const SizedBox(height: 10),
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
          const SizedBox(height: 14),
          const Divider(),
          const SizedBox(height: 10),
          _ImportOptionTile(
            key: const Key('import_samples_tile'),
            icon: Icons.auto_awesome_rounded,
            accent: BurnColors.statusSuccess,
            title: 'Load 4 Playable Sample Albums',
            subtitle: 'Generates local WAV tracks + art for instant demo & burn tests',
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
    return Material(
      color: BurnColors.cabinetElevated,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          BurnHaptics.tap();
          onTap();
        },
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: BurnColors.cabinetBorder),
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(icon, color: accent, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        fontSize: 12,
                        color: BurnColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(
                Icons.chevron_right_rounded,
                color: BurnColors.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
