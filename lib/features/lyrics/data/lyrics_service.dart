import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../../core/models/library_models.dart';
import '../../../core/storage/library_storage.dart';
import '../domain/lyrics_models.dart';

/// Injectable HTTP GET fetcher for LRCLIB lyrics downloads and unit tests.
typedef LyricsHttpFetcher = Future<({int statusCode, String body})> Function(
  Uri uri,
);

/// Downloads, caches, watches, edits, and deletes synced (LRC) and plain lyrics
/// stored locally under `<libraryRoot>/<albumId>/lyrics/<trackId>.lrc`.
class LyricsService {
  LyricsService({
    required this.storage,
    LyricsHttpFetcher? httpFetcher,
  }) : _httpFetcher = httpFetcher ?? _defaultHttpGet;

  final LibraryStorage storage;
  final LyricsHttpFetcher _httpFetcher;
  final StreamController<String> _changeController =
      StreamController<String>.broadcast();

  static const String _userAgent =
      'BurnDrop/1.2 (https://github.com/lukewaller00/MixTape)';

  void dispose() {
    unawaited(_changeController.close());
  }

  /// Loads stored lyrics for [trackId] inside [albumId], or `null` if absent.
  Future<TrackLyrics?> loadTrackLyrics(String albumId, String trackId) async {
    try {
      final file = storage.resolveTrackLyricsFile(albumId, trackId);
      if (!await file.exists()) return null;
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return null;
      final stat = await file.stat();
      return TrackLyrics.parseLrc(
        trackId: trackId,
        albumId: albumId,
        rawLrc: raw,
        source: 'local',
        updatedAt: stat.modified.toUtc(),
      );
    } catch (_) {
      return null;
    }
  }

  /// Lists all track IDs inside [albumId] that currently have a stored `.lrc` file.
  Future<Set<String>> listAlbumTracksWithLyrics(String albumId) async {
    try {
      final albumDir = storage.resolveAlbumDirectory(albumId);
      final lyricsDir = Directory(p.join(albumDir.path, 'lyrics'));
      if (!await lyricsDir.exists()) return const <String>{};
      final ids = <String>{};
      await for (final entity in lyricsDir.list(followLinks: false)) {
        if (entity is File && p.extension(entity.path).toLowerCase() == '.lrc') {
          ids.add(p.basenameWithoutExtension(entity.path));
        }
      }
      return ids;
    } catch (_) {
      return const <String>{};
    }
  }

  /// Reactive stream of a single track's lyrics.
  Stream<TrackLyrics?> watchTrackLyrics(String albumId, String trackId) {
    late final StreamController<TrackLyrics?> controller;
    StreamSubscription<String>? sub;

    Future<void> emit() async {
      final value = await loadTrackLyrics(albumId, trackId);
      if (!controller.isClosed) {
        controller.add(value);
      }
    }

    controller = StreamController<TrackLyrics?>(
      onListen: () {
        unawaited(emit());
        sub = _changeController.stream.listen((changedAlbumId) {
          if (changedAlbumId == albumId) {
            unawaited(emit());
          }
        });
      },
      onCancel: () async {
        await sub?.cancel();
        sub = null;
        if (!controller.isClosed) {
          unawaited(controller.close());
        }
      },
    );
    return controller.stream;
  }

  /// Reactive stream of track IDs inside [albumId] that have saved lyrics.
  Stream<Set<String>> watchAlbumTracksWithLyrics(String albumId) {
    late final StreamController<Set<String>> controller;
    StreamSubscription<String>? sub;

    Future<void> emit() async {
      final ids = await listAlbumTracksWithLyrics(albumId);
      if (!controller.isClosed) {
        controller.add(ids);
      }
    }

    controller = StreamController<Set<String>>(
      onListen: () {
        unawaited(emit());
        sub = _changeController.stream.listen((changedAlbumId) {
          if (changedAlbumId == albumId) {
            unawaited(emit());
          }
        });
      },
      onCancel: () async {
        await sub?.cancel();
        sub = null;
        if (!controller.isClosed) {
          unawaited(controller.close());
        }
      },
    );
    return controller.stream;
  }

  /// Saves [lyrics] as `.lrc` under `<libraryRoot>/<albumId>/lyrics/<trackId>.lrc`.
  /// Empty lyrics remove the stored file instead.
  Future<void> saveTrackLyrics(TrackLyrics lyrics) async {
    if (lyrics.lines.isEmpty) {
      await deleteTrackLyrics(lyrics.albumId, lyrics.trackId);
      return;
    }
    final file = storage.resolveTrackLyricsFile(lyrics.albumId, lyrics.trackId);
    if (!await file.parent.exists()) {
      await file.parent.create(recursive: true);
    }
    await file.writeAsString('${lyrics.toLrcString()}\n', flush: true);
    if (!_changeController.isClosed) {
      _changeController.add(lyrics.albumId);
    }
  }

  /// Deletes saved lyrics for [trackId] inside [albumId].
  Future<void> deleteTrackLyrics(String albumId, String trackId) async {
    await storage.deleteTrackLyricsFile(albumId, trackId);
    if (!_changeController.isClosed) {
      _changeController.add(albumId);
    }
  }

  /// Downloads synced or plain lyrics for a single [track] from LRCLIB
  /// (`/api/get` exact match with `/api/search` fallback) and persists them.
  Future<TrackLyrics?> downloadTrackLyrics({
    required Album album,
    required Track track,
  }) async {
    final raw = await _fetchBestLrcFromLrclib(album: album, track: track);
    if (raw == null || raw.trim().isEmpty) return null;

    final parsed = TrackLyrics.parseLrc(
      trackId: track.id,
      albumId: album.id,
      rawLrc: raw,
      source: 'lrclib',
      updatedAt: DateTime.now().toUtc(),
    );
    if (parsed.isEmpty) return null;
    await saveTrackLyrics(parsed);
    return parsed;
  }

  /// Downloads lyrics sequentially for every track in [detail].
  Future<AlbumLyricsDownloadResult> downloadAlbumLyrics(
    AlbumDetail detail, {
    bool overwriteExisting = false,
    ValueChanged<AlbumLyricsDownloadProgress>? onProgress,
  }) async {
    final tracks = detail.tracks;
    final existing = overwriteExisting
        ? const <String>{}
        : await listAlbumTracksWithLyrics(detail.album.id);

    var downloaded = 0;
    var skipped = 0;
    var notFound = 0;
    var failed = 0;

    for (var i = 0; i < tracks.length; i++) {
      final track = tracks[i];
      onProgress?.call(
        AlbumLyricsDownloadProgress(
          completed: i,
          total: tracks.length,
          downloaded: downloaded,
          currentTrackTitle: track.title,
        ),
      );

      if (!overwriteExisting && existing.contains(track.id)) {
        skipped++;
        continue;
      }

      try {
        final saved = await downloadTrackLyrics(
          album: detail.album,
          track: track,
        );
        if (saved != null) {
          downloaded++;
        } else {
          notFound++;
        }
      } catch (_) {
        failed++;
      }
    }

    onProgress?.call(
      AlbumLyricsDownloadProgress(
        completed: tracks.length,
        total: tracks.length,
        downloaded: downloaded,
        currentTrackTitle: '',
      ),
    );

    return AlbumLyricsDownloadResult(
      downloadedCount: downloaded,
      skippedCount: skipped,
      notFoundCount: notFound,
      failedCount: failed,
      totalCount: tracks.length,
    );
  }

  Future<String?> _fetchBestLrcFromLrclib({
    required Album album,
    required Track track,
  }) async {
    final getParams = <String, String>{
      'artist_name': album.artistName,
      'track_name': track.title,
      'album_name': album.title,
      if (track.durationMs > 0)
        'duration': (track.durationMs / 1000.0).round().toString(),
    };
    final getUri = Uri.https('lrclib.net', '/api/get', getParams);
    final getResp = await _httpFetcher(getUri);
    if (getResp.statusCode == 200) {
      final extracted = _extractLyricsFromJsonObject(getResp.body);
      if (extracted != null) return extracted;
    }

    final searchParams = <String, String>{
      'track_name': track.title,
      'artist_name': album.artistName,
    };
    final searchUri = Uri.https('lrclib.net', '/api/search', searchParams);
    final searchResp = await _httpFetcher(searchUri);
    if (searchResp.statusCode == 200) {
      return _extractLyricsFromSearchList(searchResp.body);
    }
    return null;
  }

  static String? _extractLyricsFromJsonObject(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) return null;
      final synced = (decoded['syncedLyrics'] as String?)?.trim() ?? '';
      if (synced.isNotEmpty) return synced;
      final plain = (decoded['plainLyrics'] as String?)?.trim() ?? '';
      if (plain.isNotEmpty) return plain;
      return null;
    } catch (_) {
      return null;
    }
  }

  static String? _extractLyricsFromSearchList(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is! List) return null;
      String? plainFallback;
      for (final item in decoded) {
        if (item is! Map<String, dynamic>) continue;
        final synced = (item['syncedLyrics'] as String?)?.trim() ?? '';
        if (synced.isNotEmpty) return synced;
        final plain = (item['plainLyrics'] as String?)?.trim() ?? '';
        if (plainFallback == null && plain.isNotEmpty) {
          plainFallback = plain;
        }
      }
      return plainFallback;
    } catch (_) {
      return null;
    }
  }

  static Future<({int statusCode, String body})> _defaultHttpGet(Uri uri) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.getUrl(uri).timeout(
            const Duration(seconds: 10),
          );
      request.headers.set(HttpHeaders.userAgentHeader, _userAgent);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close().timeout(
            const Duration(seconds: 10),
          );
      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 10));
      return (statusCode: response.statusCode, body: body);
    } finally {
      client.close(force: true);
    }
  }
}
