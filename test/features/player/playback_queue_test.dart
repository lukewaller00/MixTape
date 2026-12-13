import 'package:burndrop/core/models/models.dart';
import 'package:burndrop/features/player/data/burn_audio_handler.dart';
import 'package:burndrop/features/player/domain/playback_state.dart';
import 'package:flutter_test/flutter_test.dart';

AlbumDetail _sampleDetail() {
  final now = DateTime.utc(2026, 1, 1);
  final artist = Artist(
    id: 'artist-1',
    name: 'Analog Drift',
    sortKey: 'analog drift',
    createdAt: now,
    albumCount: 1,
  );
  final album = Album(
    id: 'album-1',
    artistId: artist.id,
    artistName: artist.name,
    title: 'Cassette Horizons',
    sourceType: AlbumSourceType.imported,
    contentFingerprint: 'fp-1',
    totalBytes: 3000,
    createdAt: now,
    trackCount: 4,
  );
  // Intentionally scrambled order across 2 discs.
  const tracks = [
    Track(
      id: 't4',
      albumId: 'album-1',
      discNumber: 2,
      trackNumber: 1,
      title: 'Side B Opener',
      durationMs: 12000,
      filePath: 'album-1/tracks/02_01_side_b.wav',
      mimeType: 'audio/wav',
      fileSizeBytes: 1000,
      sha256: 'hash4',
    ),
    Track(
      id: 't2',
      albumId: 'album-1',
      discNumber: 1,
      trackNumber: 2,
      title: 'Oxide Sky',
      durationMs: 12000,
      filePath: 'album-1/tracks/01_02_oxide_sky.wav',
      mimeType: 'audio/wav',
      fileSizeBytes: 1000,
      sha256: 'hash2',
    ),
    Track(
      id: 't1',
      albumId: 'album-1',
      discNumber: 1,
      trackNumber: 1,
      title: 'Tape Warmup',
      durationMs: 10000,
      filePath: 'album-1/tracks/01_01_tape_warmup.wav',
      mimeType: 'audio/wav',
      fileSizeBytes: 1000,
      sha256: 'hash1',
    ),
    Track(
      id: 't3',
      albumId: 'album-1',
      discNumber: 1,
      trackNumber: 3,
      title: 'Side A Closer',
      durationMs: 15000,
      filePath: 'album-1/tracks/01_03_side_a_closer.wav',
      mimeType: 'audio/wav',
      fileSizeBytes: 1000,
      sha256: 'hash3',
    ),
  ];
  return AlbumDetail(album: album, artist: artist, tracks: tracks);
}

void main() {
  group('Album-first queue & PlaybackController', () {
    test('orderAlbumTracksForQueue sorts deterministically by disc then track then title', () {
      final ordered = orderAlbumTracksForQueue(_sampleDetail().tracks);
      expect(ordered.map((t) => t.id).toList(), ['t1', 't2', 't3', 't4']);
    });

    test('InMemoryPlaybackController manages album queue, seek clamping, and transport actions', () async {
      final controller = InMemoryPlaybackController();
      addTearDown(controller.dispose);

      expect(controller.currentState.hasTrack, isFalse);

      await controller.playAlbum(_sampleDetail(), initialTrackIndex: 1);
      expect(controller.currentState.isPlaying, isTrue);
      expect(controller.currentState.currentTrack?.id, 't2');
      expect(controller.currentState.queue.map((t) => t.id), ['t1', 't2', 't3', 't4']);
      expect(controller.currentState.hasNext, isTrue);
      expect(controller.currentState.hasPrevious, isTrue);

      // Pause / toggle
      await controller.togglePlayPause();
      expect(controller.currentState.status, PlaybackStatus.paused);
      await controller.togglePlayPause();
      expect(controller.currentState.status, PlaybackStatus.playing);

      // Seek clamps to [0, duration]
      await controller.seek(const Duration(seconds: 6));
      expect(controller.currentState.position, const Duration(seconds: 6));
      expect(controller.currentState.progress, closeTo(0.5, 0.001));

      await controller.seek(const Duration(seconds: 99));
      expect(controller.currentState.position, const Duration(seconds: 12));

      // Previous after >3s rewinds current track to 0 instead of jumping back
      await controller.skipToPrevious();
      expect(controller.currentState.currentTrack?.id, 't2');
      expect(controller.currentState.position, Duration.zero);

      // Previous at 0s jumps to track 0
      await controller.skipToPrevious();
      expect(controller.currentState.currentTrack?.id, 't1');

      // Next advances through multi-disc queue
      await controller.skipToQueueIndex(2);
      expect(controller.currentState.currentTrack?.id, 't3');
      await controller.skipToNext();
      expect(controller.currentState.currentTrack?.id, 't4');
      expect(controller.currentState.hasNext, isFalse);

      await controller.stop();
      expect(controller.currentState.hasTrack, isFalse);
      expect(controller.currentState.status, PlaybackStatus.idle);
    });
  });
}
