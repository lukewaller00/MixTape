import 'package:flutter/material.dart';

import '../../../core/theme/theme.dart';

/// Empty CD Shelf state with tactile blank-CD visual, DRM-free positioning,
/// and instant-testability CTAs (`Load Sample Albums`, `Import Music`, and
/// `Receive CD`) per `docs/PRD.md` §4 Journey E & §6.
class EmptyShelfView extends StatelessWidget {
  const EmptyShelfView({
    super.key,
    required this.isLoadingSamples,
    required this.isImporting,
    required this.onLoadSampleAlbums,
    required this.onImportMusic,
    required this.onReceiveCd,
  });

  final bool isLoadingSamples;
  final bool isImporting;
  final VoidCallback onLoadSampleAlbums;
  final VoidCallback onImportMusic;
  final VoidCallback onReceiveCd;

  @override
  Widget build(BuildContext context) {
    final busy = isLoadingSamples || isImporting;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 96),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: BurnColors.cabinetSurface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: BurnColors.cabinetBorder),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.45),
                  blurRadius: 24,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SpinningCdDisc(
                  size: 132,
                  isBlankCdr: true,
                  discLabel: 'BURNDROP CD-R',
                ),
                const SizedBox(height: 20),
                const Text(
                  'CD RACK EMPTY',
                  style: BurnTextStyles.rackLabel,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Your Local Album Shelf',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.3,
                  ),
                ),
                const SizedBox(height: 10),
                const Text(
                  'Import your own DRM-free MP3, FLAC, WAV, or M4A albums—or load 4 playable sample CDs right now to test A–Z sorting, playback, and phone-to-phone burning.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.45,
                    color: BurnColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 22),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    key: const Key('empty_load_samples_btn'),
                    onPressed: busy
                        ? null
                        : () {
                            BurnHaptics.tap();
                            onLoadSampleAlbums();
                          },
                    icon: isLoadingSamples
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.2,
                              color: Color(0xFF190A02),
                            ),
                          )
                        : const Icon(Icons.auto_awesome_rounded),
                    label: Text(
                      isLoadingSamples
                          ? 'Generating 4 Sample CDs…'
                          : 'Load Sample Albums',
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    key: const Key('empty_import_music_btn'),
                    onPressed: busy
                        ? null
                        : () {
                            BurnHaptics.tap();
                            onImportMusic();
                          },
                    icon: isImporting
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: BurnColors.laserCyan,
                            ),
                          )
                        : const Icon(Icons.folder_open_rounded),
                    label: Text(isImporting ? 'Importing…' : 'Import Music'),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: TextButton.icon(
                    key: const Key('empty_receive_cd_btn'),
                    onPressed: busy
                        ? null
                        : () {
                            BurnHaptics.tap();
                            onReceiveCd();
                          },
                    icon: const Icon(Icons.wifi_tethering_rounded),
                    label: const Text('Receive CD from a Friend'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
