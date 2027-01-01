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
    this.width = 144,
    this.enableHero = true,
  });

  final Album album;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final File? coverFile;
  final double width;
  final bool enableHero;

  @override
  Widget build(BuildContext context) {
    final subtitleParts = <String>[
      if (album.releaseYear != null) '${album.releaseYear}',
      '${album.trackCount} ${album.trackCount == 1 ? 'track' : 'tracks'}',
    ];

    final artwork = JewelCaseArt(
      albumTitle: album.title,
      artistName: album.artistName,
      coverFile: coverFile,
      isBurnedCd: album.isBurnedCd,
      size: width,
      borderRadius: BurnRadius.sm,
    );
    final heroArtwork = enableHero
        ? Hero(
            tag: albumCoverHeroTag(album.id),
            createRectTween: burnCoverRectTween,
            flightShuttleBuilder: buildAlbumCoverFlightShuttle(
              albumTitle: album.title,
              artistName: album.artistName,
              coverFile: coverFile,
              palette: AlbumVisualPalette.fromMetadata(
                album.title,
                album.artistName,
              ),
            ),
            child: artwork,
          )
        : artwork;

    return PressableScale(
      child: SizedBox(
        width: width,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: Key('album_card_${album.id}'),
            borderRadius: BorderRadius.circular(BurnRadius.sm),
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
                heroArtwork,
                const SizedBox(height: BurnSpace.s100),
                Text(
                  album.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: BurnColors.textPrimary,
                    letterSpacing: -0.1,
                  ),
                ),
                const SizedBox(height: BurnSpace.s050),
                Text(
                  subtitleParts.join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (album.isBurnedCd) ...[
                  const SizedBox(height: BurnSpace.s050),
                  CdrProvenanceBadge(
                    burnedFromName: album.burnedFromName,
                    burnedAt: album.burnedAt,
                    compact: true,
                  ),
                ] else if (album.isCustom) ...[
                  const SizedBox(height: BurnSpace.s050),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: BurnSpace.s075,
                      vertical: BurnSpace.s025,
                    ),
                    decoration: BoxDecoration(
                      color: BurnColors.cdPrismViolet.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(BurnRadius.pill),
                      border: Border.all(
                        color: BurnColors.cdPrismViolet.withValues(alpha: 0.42),
                        width: 0.8,
                      ),
                    ),
                    child: const Text(
                      'CUSTOM',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.6,
                        color: BurnColors.cdPrismViolet,
                      ),
                    ),
                  ),
                ],
              ],
            ),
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
    this.horizontalStart = BurnSpace.s200,
  });

  final Artist artist;
  final bool showLetterBadge;
  final double horizontalStart;

  @override
  Widget build(BuildContext context) {
    final cdLabel = artist.albumCount == 1 ? '1 CD' : '${artist.albumCount} CDs';

    return Padding(
      padding: EdgeInsets.fromLTRB(
        horizontalStart,
        BurnSpace.s300,
        BurnSpace.s600,
        BurnSpace.s150,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          if (showLetterBadge) ...[
            SizedBox(
              width: 20,
              child: Text(
                artist.spineSection,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: BurnColors.laserAmber,
                ),
              ),
            ),
            const SizedBox(width: BurnSpace.s100),
          ],
          Expanded(
            child: Text(
              artist.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          const SizedBox(width: BurnSpace.s100),
          Text(
            cdLabel,
            style: BurnTextStyles.deckReadoutMuted.copyWith(
              fontSize: 12,
              color: BurnColors.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}
