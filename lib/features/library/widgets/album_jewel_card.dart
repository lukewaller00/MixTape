import 'dart:io';

import 'package:flutter/material.dart';

import '../../../core/models/library_models.dart';
import '../../../core/theme/theme.dart';

/// Tactile jewel-case / metallic CD-R album card displayed under each artist on
/// the A–Z CD Shelf (`docs/PRD.md` §4 Journey B).
class AlbumJewelCard extends StatelessWidget {
  const AlbumJewelCard({
    super.key,
    required this.album,
    required this.onTap,
    this.onLongPress,
    this.coverFile,
    this.width = 148,
  });

  final Album album;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final File? coverFile;
  final double width;

  @override
  Widget build(BuildContext context) {
    final subtitleParts = <String>[
      if (album.releaseYear != null) '${album.releaseYear}',
      '${album.trackCount} ${album.trackCount == 1 ? 'track' : 'tracks'}',
    ];

    return SizedBox(
      width: width,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: Key('album_card_${album.id}'),
          borderRadius: BorderRadius.circular(10),
          onTap: () {
            BurnHaptics.tap();
            onTap();
          },
          onLongPress: onLongPress == null
              ? null
              : () {
                  BurnHaptics.lockOnPulse();
                  onLongPress!();
                },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              JewelCaseArt(
                albumTitle: album.title,
                artistName: album.artistName,
                coverFile: coverFile,
                isBurnedCd: album.isBurnedCd,
                size: width,
              ),
              const SizedBox(height: 8),
              Text(
                album.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: BurnColors.textPrimary,
                  letterSpacing: -0.1,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitleParts.join(' • '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: BurnColors.textSecondary,
                ),
              ),
              if (album.isBurnedCd) ...[
                const SizedBox(height: 3),
                CdrProvenanceBadge(
                  burnedFromName: album.burnedFromName,
                  burnedAt: album.burnedAt,
                  compact: true,
                ),
              ] else if (album.isCustom) ...[
                const SizedBox(height: 3),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: BurnColors.laserCyanDim,
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(
                      color: BurnColors.laserCyan.withValues(alpha: 0.45),
                    ),
                  ),
                  child: const Text(
                    'CUSTOM ALBUM',
                    style: TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.6,
                      color: BurnColors.laserCyan,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Stereo-cabinet section header for each artist on the A–Z CD Shelf.
class ArtistSectionHeader extends StatelessWidget {
  const ArtistSectionHeader({
    super.key,
    required this.artist,
    required this.showLetterBadge,
  });

  final Artist artist;
  final bool showLetterBadge;

  @override
  Widget build(BuildContext context) {
    final cdLabel = artist.albumCount == 1 ? '1 CD' : '${artist.albumCount} CDs';

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 44, 10),
      child: Row(
        children: [
          if (showLetterBadge) ...[
            Container(
              width: 26,
              height: 26,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: BurnColors.laserAmberDim,
                borderRadius: BorderRadius.circular(7),
                border: Border.all(
                  color: BurnColors.laserAmber.withValues(alpha: 0.65),
                ),
              ),
              child: Text(
                artist.spineSection,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w900,
                  color: BurnColors.laserAmber,
                ),
              ),
            ),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: Text(
              artist.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.2,
                color: BurnColors.textPrimary,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: BurnColors.cabinetSurface,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: BurnColors.cabinetBorder),
            ),
            child: Text(
              cdLabel,
              style: BurnTextStyles.deckReadoutMuted.copyWith(fontSize: 11),
            ),
          ),
        ],
      ),
    );
  }
}
