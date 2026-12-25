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

    return SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(
            horizontal: BurnSpace.s300,
            vertical: BurnSpace.s400,
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Subtle ambient studio glow around the minimal optical disc
                Stack(
                  alignment: Alignment.center,
                  children: [
                    Container(
                      width: 224,
                      height: 224,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(
                          colors: [
                            Colors.white.withValues(alpha: 0.06),
                            Colors.transparent,
                          ],
                        ),
                      ),
                    ),
                    const SpinningCdDisc(
                      size: 160,
                      isBlankCdr: true,
                    ),
                  ],
                ),
                const SizedBox(height: BurnSpace.s300),
                Text(
                  'CD RACK EMPTY',
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: BurnColors.textMuted,
                      ),
                ),
                const SizedBox(height: BurnSpace.s100),
                Text(
                  'Your Audio Shelf',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
                const SizedBox(height: BurnSpace.s150),
                Text(
                  'Import DRM-free FLAC, MP3, or WAV albums—or receive a burned disc directly from a friend.',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: BurnColors.textSecondary,
                      ),
                ),
                const SizedBox(height: BurnSpace.s400),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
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
                              color: Color(0xFF140802),
                            ),
                          )
                        : const Icon(Icons.folder_open_rounded, size: 18),
                    label: Text(isImporting ? 'Importing…' : 'Import Music'),
                  ),
                ),
                const SizedBox(height: BurnSpace.s150),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    key: const Key('empty_receive_cd_btn'),
                    onPressed: busy
                        ? null
                        : () {
                            BurnHaptics.tap();
                            onReceiveCd();
                          },
                    icon: const Icon(Icons.wifi_tethering_rounded, size: 18),
                    label: const Text('Receive CD'),
                  ),
                ),
                const SizedBox(height: BurnSpace.s100),
                TextButton.icon(
                  key: const Key('empty_load_samples_btn'),
                  style: TextButton.styleFrom(
                    foregroundColor: BurnColors.textSecondary,
                  ),
                  onPressed: busy
                      ? null
                      : () {
                          BurnHaptics.tap();
                          onLoadSampleAlbums();
                        },
                  icon: isLoadingSamples
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: BurnColors.textSecondary,
                          ),
                        )
                      : const Icon(Icons.auto_awesome_outlined, size: 16),
                  label: Text(
                    isLoadingSamples
                        ? 'Generating 4 sample albums…'
                        : 'Load Sample Albums',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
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
