import 'dart:convert';
import 'dart:io';

import 'package:burndrop/core/models/library_models.dart';
import 'package:burndrop/core/storage/library_storage.dart';
import 'package:burndrop/features/lyrics/data/lyrics_service.dart';
import 'package:burndrop/features/lyrics/domain/lyrics_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tempDir;
  late LibraryStorage storage;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('burndrop_lyrics_test_');
    storage = LibraryStorage(
      libraryRoot: Directory(p.join(tempDir.path, 'library')),
      incomingRoot: Directory(p.join(tempDir.path, 'incoming')),
    );
    await storage.ensureRootDirectories();
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('TrackLyrics LRC parsing & sync math', () {
    test('parses metadata tags, offset, multi-timestamp lines, and 2/3-digit fractional seconds', () {
      const raw = '''
[ti:Neon Overpass]
[ar:Analog Drift]
[al:Cassette Horizons]
[offset:500]
[00:12.34] First line
[00:20.125][01:05.50] Repeated chorus
[00:15.00] Inserted earlier
''';
      final parsed = TrackLyrics.parseLrc(
        trackId: 'tr-1',
        albumId: 'alb-1',
        rawLrc: raw,
        source: 'lrclib',
      );

      expect(parsed.isSynced, isTrue);
      expect(parsed.offsetMs, 500);
      expect(parsed.lines.length, 4);
      expect(parsed.lines[0].text, 'First line');
      expect(parsed.lines[0].timestampMs, 12340);
      expect(parsed.lines[1].text, 'Inserted earlier');
      expect(parsed.lines[1].timestampMs, 15000);
      expect(parsed.lines[2].text, 'Repeated chorus');
      expect(parsed.lines[2].timestampMs, 20125);
      expect(parsed.lines[3].text, 'Repeated chorus');
      expect(parsed.lines[3].timestampMs, 65500);

      // Offset +500ms means first line activates at 12840ms
      expect(parsed.activeLineIndexAt(const Duration(milliseconds: 12500)), -1);
      expect(parsed.activeLineIndexAt(const Duration(milliseconds: 12840)), 0);
      expect(parsed.activeLineIndexAt(const Duration(milliseconds: 16000)), 1);
      expect(parsed.activeLineIndexAt(const Duration(milliseconds: 21000)), 2);

      // Negative offset shifts earlier
      final shifted = parsed.copyWith(offsetMs: -1000);
      expect(shifted.activeLineIndexAt(const Duration(milliseconds: 11340)), 0);

      // Round-trip LRC serialization
      final serialized = parsed.toLrcString();
      expect(serialized, contains('[offset:500]'));
      expect(serialized, contains('[00:12.34] First line'));
      final reparsed = TrackLyrics.parseLrc(
        trackId: 'tr-1',
        albumId: 'alb-1',
        rawLrc: serialized,
      );
      expect(reparsed.offsetMs, 500);
      expect(reparsed.lines.length, 4);
      expect(reparsed.lines.first.text, 'First line');
    });

    test('falls back cleanly to plain lyrics when no timestamps exist', () {
      const raw = 'Line one\n\nLine two\nLine three';
      final parsed = TrackLyrics.parseLrc(
        trackId: 'tr-2',
        albumId: 'alb-1',
        rawLrc: raw,
      );

      expect(parsed.isSynced, isFalse);
      expect(parsed.lines.length, 3);
      expect(parsed.activeLineIndexAt(const Duration(seconds: 10)), -1);
    });
  });

  group('LyricsService storage & LRCLIB download', () {
    final now = DateTime.utc(2026, 12, 1);
    final album = Album(
      id: 'alb-1',
      artistId: 'art-1',
      artistName: 'Analog Drift',
      title: 'Cassette Horizons',
      sourceType: AlbumSourceType.imported,
      contentFingerprint: 'f' * 64,
      totalBytes: 10000,
      createdAt: now,
      trackCount: 2,
    );
    const track1 = Track(
      id: 'tr-1',
      albumId: 'alb-1',
      title: 'Neon Overpass',
      durationMs: 242000,
      filePath: 'alb-1/tracks/01_01_neon_overpass.flac',
      mimeType: 'audio/flac',
      fileSizeBytes: 5000,
      sha256: 'a',
    );
    const track2 = Track(
      id: 'tr-2',
      albumId: 'alb-1',
      title: 'Oxide Sky',
      durationMs: 180000,
      filePath: 'alb-1/tracks/01_02_oxide_sky.flac',
      mimeType: 'audio/flac',
      fileSizeBytes: 5000,
      sha256: 'b',
    );
    final detail = AlbumDetail(
      album: album,
      artist: Artist(
        id: 'art-1',
        name: 'Analog Drift',
        sortKey: 'analog drift',
        createdAt: now,
        albumCount: 1,
      ),
      tracks: const [track1, track2],
    );

    test('save, load, watch, list, and delete local .lrc files', () async {
      final service = LyricsService(storage: storage);
      addTearDown(service.dispose);

      final emissions = <TrackLyrics?>[];
      final sub = service.watchTrackLyrics(album.id, track1.id).listen(emissions.add);
      addTearDown(sub.cancel);

      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(await service.loadTrackLyrics(album.id, track1.id), isNull);

      final lyrics = TrackLyrics.parseLrc(
        trackId: track1.id,
        albumId: album.id,
        rawLrc: '[00:05.00] Midnight static\n[00:10.00] Glowing dial',
        source: 'manual',
      );
      await service.saveTrackLyrics(lyrics);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final loaded = await service.loadTrackLyrics(album.id, track1.id);
      expect(loaded, isNotNull);
      expect(loaded!.lines.length, 2);
      expect(await service.listAlbumTracksWithLyrics(album.id), {track1.id});

      await service.deleteTrackLyrics(album.id, track1.id);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(await service.loadTrackLyrics(album.id, track1.id), isNull);
      expect(emissions.length, greaterThanOrEqualTo(3));
      await sub.cancel();
    });

    test('downloads exact LRCLIB /api/get hit and falls back to /api/search on 404', () async {
      final requestedUris = <Uri>[];
      final service = LyricsService(
        storage: storage,
        httpFetcher: (uri) async {
          requestedUris.add(uri);
          if (uri.path == '/api/get' && uri.queryParameters['track_name'] == 'Neon Overpass') {
            return (
              statusCode: 200,
              body: jsonEncode({
                'syncedLyrics': '[00:02.00] Neon lights\n[00:08.00] Over the highway',
                'plainLyrics': 'Neon lights\nOver the highway',
              }),
            );
          }
          if (uri.path == '/api/get' && uri.queryParameters['track_name'] == 'Oxide Sky') {
            return (statusCode: 404, body: '{}');
          }
          if (uri.path == '/api/search' && uri.queryParameters['track_name'] == 'Oxide Sky') {
            return (
              statusCode: 200,
              body: jsonEncode([
                {'plainLyrics': 'Plain only'},
                {'syncedLyrics': '[00:04.50] Rust clouds drifting'},
              ]),
            );
          }
          return (statusCode: 404, body: '[]');
        },
      );
      addTearDown(service.dispose);

      final t1 = await service.downloadTrackLyrics(album: album, track: track1);
      expect(t1, isNotNull);
      expect(t1!.isSynced, isTrue);
      expect(t1.lines.first.text, 'Neon lights');

      final t2 = await service.downloadTrackLyrics(album: album, track: track2);
      expect(t2, isNotNull);
      expect(t2!.isSynced, isTrue);
      expect(t2.lines.first.text, 'Rust clouds drifting');

      expect(requestedUris.any((u) => u.path == '/api/search'), isTrue);
    });

    test('batch downloadAlbumLyrics reports progress and skips existing when overwriteExisting=false', () async {
      final service = LyricsService(
        storage: storage,
        httpFetcher: (uri) async {
          if (uri.path == '/api/get') {
            return (
              statusCode: 200,
              body: jsonEncode({
                'syncedLyrics': '[00:01.00] Sample line',
              }),
            );
          }
          return (statusCode: 404, body: '[]');
        },
      );
      addTearDown(service.dispose);

      await service.saveTrackLyrics(
        TrackLyrics.parseLrc(
          trackId: track1.id,
          albumId: album.id,
          rawLrc: '[00:01.00] Existing line',
        ),
      );

      final ticks = <AlbumLyricsDownloadProgress>[];
      final result = await service.downloadAlbumLyrics(
        detail,
        overwriteExisting: false,
        onProgress: ticks.add,
      );

      expect(result.totalCount, 2);
      expect(result.skippedCount, 1);
      expect(result.downloadedCount, 1);
      expect(result.failedCount, 0);
      expect(result.notFoundCount, 0);
      expect(ticks.last.completed, 2);
    });
  });
}
