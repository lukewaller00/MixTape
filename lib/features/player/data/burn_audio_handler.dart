import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:just_audio/just_audio.dart';

import '../../../core/models/models.dart';
import '../../../core/storage/library_storage.dart';
import '../domain/playback_state.dart';

/// Deterministic album-first queue ordering (`discNumber ASC, trackNumber ASC,
/// title.toLowerCase() ASC`) matching `docs/ARCHITECTURE.md` §5 & §9.
List<Track> orderAlbumTracksForQueue(List<Track> tracks) {
  final ordered = List<Track>.from(tracks)
    ..sort((a, b) {
      final byDisc = a.discNumber.compareTo(b.discNumber);
      if (byDisc != 0) return byDisc;
      final byTrack = a.trackNumber.compareTo(b.trackNumber);
      if (byTrack != 0) return byTrack;
      return a.title.toLowerCase().compareTo(b.title.toLowerCase());
    });
  return List.unmodifiable(ordered);
}

/// Singleton [AudioHandler] wrapping [AudioPlayer] (`just_audio`) with gapless
/// album-first queuing, Android `MediaSession` / iOS Control Center metadata,
/// and `audio_session` interruption / becoming-noisy handling.
class BurnAudioHandler extends BaseAudioHandler
    with QueueHandler, SeekHandler
    implements PlaybackController {
  BurnAudioHandler({
    required this.storage,
    AudioPlayer? player,
  }) : _player = player ?? AudioPlayer() {
    _bindPlayerStreams();
    unawaited(_configureAudioSession());
  }

  final LibraryStorage storage;
  final AudioPlayer _player;

  final StreamController<BurnPlaybackState> _stateController =
      StreamController<BurnPlaybackState>.broadcast();
  BurnPlaybackState _currentState = const BurnPlaybackState();

  final List<StreamSubscription<dynamic>> _subscriptions = [];
  Album? _currentAlbum;
  List<Track> _currentQueue = const [];
  bool _resumeAfterInterruption = false;
  bool _disposed = false;
  int _playRequestId = 0;

  @override
  BurnPlaybackState get currentState => _currentState;

  @override
  Stream<BurnPlaybackState> get stateStream async* {
    yield _currentState;
    yield* _stateController.stream;
  }

  /// Initializes [BurnAudioHandler] registered with `audio_service` for Android
  /// `MediaSession` + foreground `mediaPlayback` service and iOS Lock Screen.
  static Future<BurnAudioHandler> init({
    required LibraryStorage storage,
  }) async {
    return AudioService.init<BurnAudioHandler>(
      builder: () => BurnAudioHandler(storage: storage),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.burndrop.burndrop.channel.audio',
        androidNotificationChannelName: 'BurnDrop Playback',
        androidNotificationChannelDescription:
            'Local album playback controls for BurnDrop',
        androidNotificationOngoing: true,
        androidStopForegroundOnPause: true,
      ),
    );
  }

  Future<void> _configureAudioSession() async {
    try {
      final session = await AudioSession.instance;
      await session.configure(const AudioSessionConfiguration.music());

      _subscriptions.add(
        session.becomingNoisyEventStream.listen((_) {
          if (_player.playing) {
            unawaited(pause());
          }
        }),
      );

      _subscriptions.add(
        session.interruptionEventStream.listen((event) {
          if (event.begin) {
            switch (event.type) {
              case AudioInterruptionType.duck:
                unawaited(_player.setVolume(0.3));
              case AudioInterruptionType.pause:
              case AudioInterruptionType.unknown:
                _resumeAfterInterruption = _player.playing;
                if (_player.playing) {
                  unawaited(pause());
                }
            }
          } else {
            switch (event.type) {
              case AudioInterruptionType.duck:
                unawaited(_player.setVolume(1.0));
              case AudioInterruptionType.pause:
                if (_resumeAfterInterruption) {
                  _resumeAfterInterruption = false;
                  unawaited(play());
                }
              case AudioInterruptionType.unknown:
                _resumeAfterInterruption = false;
            }
          }
        }),
      );
    } catch (_) {
      // Headless / desktop test hosts may lack audio_session platform plugin.
    }
  }

  void _bindPlayerStreams() {
    _subscriptions.add(
      _player.playbackEventStream.listen(
        _broadcastAudioServiceState,
        onError: (Object error, StackTrace stack) {
          _emitState(
            currentState.copyWith(
              status: PlaybackStatus.error,
              errorMessage: error.toString(),
            ),
          );
        },
      ),
    );

    _subscriptions.add(
      _player.playerStateStream.listen((playerState) {
        final mapped = _mapStatus(playerState);
        _emitState(
          currentState.copyWith(
            status: mapped,
            clearError: mapped != PlaybackStatus.error,
          ),
        );
      }),
    );

    _subscriptions.add(
      _player.currentIndexStream.listen((index) {
        if (index == null || index < 0 || index >= _currentQueue.length) {
          return;
        }
        final q = queue.value;
        if (index < q.length) {
          mediaItem.add(q[index]);
        }
        final track = _currentQueue[index];
        _emitState(
          currentState.copyWith(
            currentIndex: index,
            duration: _player.duration ?? track.duration,
          ),
        );
      }),
    );

    _subscriptions.add(
      _player.positionStream.listen((pos) {
        _emitState(currentState.copyWith(position: pos));
      }),
    );

    _subscriptions.add(
      _player.bufferedPositionStream.listen((buf) {
        _emitState(currentState.copyWith(bufferedPosition: buf));
      }),
    );

    _subscriptions.add(
      _player.durationStream.listen((dur) {
        if (dur == null) return;
        final currentItem = mediaItem.value;
        if (currentItem != null && currentItem.duration != dur) {
          mediaItem.add(currentItem.copyWith(duration: dur));
        }
        _emitState(currentState.copyWith(duration: dur));
      }),
    );
  }

  @override
  Future<void> playAlbum(
    AlbumDetail detail, {
    int initialTrackIndex = 0,
  }) async {
    final orderedTracks = orderAlbumTracksForQueue(detail.tracks);
    if (orderedTracks.isEmpty) return;

    final requestId = ++_playRequestId;
    final safeIndex = initialTrackIndex.clamp(0, orderedTracks.length - 1);
    _currentAlbum = detail.album;
    _currentQueue = orderedTracks;

    Uri? artUri;
    if (detail.album.coverPath != null && detail.album.coverPath!.isNotEmpty) {
      try {
        final coverFile = storage.resolveLibraryFile(detail.album.coverPath!);
        if (await coverFile.exists()) {
          artUri = Uri.file(coverFile.path);
        }
      } catch (_) {}
    }
    if (_disposed || requestId != _playRequestId) return;

    final mediaItems = <MediaItem>[];
    final sources = <AudioSource>[];
    for (final track in orderedTracks) {
      final File audioFile = storage.resolveLibraryFile(track.filePath);
      final item = MediaItem(
        id: track.id,
        album: detail.album.title,
        artist: detail.artist.name,
        title: track.title,
        duration: track.durationMs > 0 ? track.duration : null,
        artUri: artUri,
        extras: <String, dynamic>{
          'albumId': detail.album.id,
          'filePath': audioFile.path,
          'discNumber': track.discNumber,
          'trackNumber': track.trackNumber,
        },
      );
      mediaItems.add(item);
      sources.add(AudioSource.file(audioFile.path, tag: item));
    }

    queue.add(mediaItems);
    mediaItem.add(mediaItems[safeIndex]);
    _emitState(
      BurnPlaybackState(
        status: PlaybackStatus.loading,
        album: detail.album,
        queue: orderedTracks,
        currentIndex: safeIndex,
        position: Duration.zero,
        bufferedPosition: Duration.zero,
        duration: orderedTracks[safeIndex].duration,
      ),
    );

    try {
      final session = await AudioSession.instance;
      await session.setActive(true);
    } catch (_) {}
    if (_disposed || requestId != _playRequestId) return;

    try {
      // Gapless local playback across all album tracks.
      final playlist = ConcatenatingAudioSource(
        useLazyPreparation: true,
        children: sources,
      );
      await _player.setAudioSource(
        playlist,
        initialIndex: safeIndex,
        initialPosition: Duration.zero,
      );
      if (_disposed || requestId != _playRequestId) return;
      _startPlaybackNonBlocking(requestId);
    } on PlayerInterruptedException {
      // Interrupted by a newer playAlbum/stop call; ignore cleanly.
    } catch (e) {
      if (_disposed || requestId != _playRequestId) return;
      _emitState(
        currentState.copyWith(
          status: PlaybackStatus.error,
          errorMessage: 'Playback failed: $e',
        ),
      );
    }
  }

  @override
  Future<void> playPlaylist(
    PlaylistDetail detail, {
    int initialTrackIndex = 0,
  }) async {
    if (detail.entries.isEmpty) return;

    final requestId = ++_playRequestId;
    final safeIndex = initialTrackIndex.clamp(0, detail.entries.length - 1);
    final tracks = detail.entries.map((e) => e.track).toList(growable: false);

    String? firstCoverPath = detail.playlist.coverPath;
    if (firstCoverPath == null || firstCoverPath.isEmpty) {
      for (final entry in detail.entries) {
        if (entry.coverPath != null && entry.coverPath!.isNotEmpty) {
          firstCoverPath = entry.coverPath;
          break;
        }
      }
    }

    final displayAlbum = Album(
      id: 'playlist:${detail.playlist.id}',
      artistId: 'playlist',
      artistName: '${detail.entries.length} ${detail.entries.length == 1 ? 'song' : 'songs'} • Playlist',
      title: detail.playlist.name,
      coverPath: firstCoverPath,
      sourceType: AlbumSourceType.custom,
      contentFingerprint: 'playlist:${detail.playlist.id}',
      totalBytes: tracks.fold(0, (sum, t) => sum + t.fileSizeBytes),
      createdAt: detail.playlist.createdAt,
      trackCount: tracks.length,
    );

    _currentAlbum = displayAlbum;
    _currentQueue = tracks;

    final mediaItems = <MediaItem>[];
    final sources = <AudioSource>[];
    for (final entry in detail.entries) {
      final track = entry.track;
      final audioFile = storage.resolveLibraryFile(track.filePath);
      Uri? artUri;
      if (entry.coverPath != null && entry.coverPath!.isNotEmpty) {
        try {
          final coverFile = storage.resolveLibraryFile(entry.coverPath!);
          if (await coverFile.exists()) {
            artUri = Uri.file(coverFile.path);
          }
        } catch (_) {}
      }
      if (_disposed || requestId != _playRequestId) return;

      final item = MediaItem(
        id: track.id,
        album: entry.albumTitle,
        artist: entry.artistName,
        title: track.title,
        duration: track.durationMs > 0 ? track.duration : null,
        artUri: artUri,
        extras: <String, dynamic>{
          'playlistId': detail.playlist.id,
          'albumId': track.albumId,
          'filePath': audioFile.path,
          'discNumber': track.discNumber,
          'trackNumber': track.trackNumber,
        },
      );
      mediaItems.add(item);
      sources.add(AudioSource.file(audioFile.path, tag: item));
    }

    queue.add(mediaItems);
    mediaItem.add(mediaItems[safeIndex]);
    _emitState(
      BurnPlaybackState(
        status: PlaybackStatus.loading,
        album: displayAlbum,
        queue: tracks,
        currentIndex: safeIndex,
        position: Duration.zero,
        bufferedPosition: Duration.zero,
        duration: tracks[safeIndex].duration,
      ),
    );

    try {
      final session = await AudioSession.instance;
      await session.setActive(true);
    } catch (_) {}
    if (_disposed || requestId != _playRequestId) return;

    try {
      final playlist = ConcatenatingAudioSource(
        useLazyPreparation: true,
        children: sources,
      );
      await _player.setAudioSource(
        playlist,
        initialIndex: safeIndex,
        initialPosition: Duration.zero,
      );
      if (_disposed || requestId != _playRequestId) return;
      _startPlaybackNonBlocking(requestId);
    } on PlayerInterruptedException {
      // Interrupted by a newer call; ignore cleanly.
    } catch (e) {
      if (_disposed || requestId != _playRequestId) return;
      _emitState(
        currentState.copyWith(
          status: PlaybackStatus.error,
          errorMessage: 'Playback failed: $e',
        ),
      );
    }
  }

  void _startPlaybackNonBlocking(int requestId) {
    unawaited(
      _player.play().catchError((Object e) {
        if (_disposed ||
            requestId != _playRequestId ||
            e is PlayerInterruptedException) {
          return;
        }
        _emitState(
          currentState.copyWith(
            status: PlaybackStatus.error,
            errorMessage: 'Playback failed: $e',
          ),
        );
      }),
    );
  }

  @override
  Future<void> play() async {
    if (!_currentState.hasTrack) return;
    final requestId = ++_playRequestId;
    if (_player.processingState == ProcessingState.completed) {
      await _player.seek(Duration.zero, index: 0);
      if (_disposed || requestId != _playRequestId) return;
    }
    _startPlaybackNonBlocking(requestId);
  }

  @override
  Future<void> pause() {
    _playRequestId++;
    return _player.pause();
  }

  @override
  Future<void> togglePlayPause() async {
    if (_player.playing) {
      await pause();
    } else {
      await play();
    }
  }

  @override
  Future<void> seek(Duration position) async {
    final maxDur = _player.duration ?? currentState.duration;
    final clamped = position < Duration.zero
        ? Duration.zero
        : (maxDur > Duration.zero && position > maxDur ? maxDur : position);
    await _player.seek(clamped);
  }

  @override
  Future<void> skipToNext() async {
    if (_player.hasNext) {
      await _player.seekToNext();
    }
  }

  @override
  Future<void> skipToPrevious() async {
    if (_player.position > const Duration(seconds: 3)) {
      await _player.seek(Duration.zero);
    } else if (_player.hasPrevious) {
      await _player.seekToPrevious();
    } else {
      await _player.seek(Duration.zero);
    }
  }

  @override
  Future<void> skipToQueueItem(int index) => skipToQueueIndex(index);

  @override
  Future<void> skipToQueueIndex(int index) async {
    if (index < 0 || index >= _currentQueue.length) return;
    final requestId = ++_playRequestId;
    await _player.seek(Duration.zero, index: index);
    if (_disposed || requestId != _playRequestId) return;
    if (!_player.playing) {
      _startPlaybackNonBlocking(requestId);
    }
  }

  @override
  Future<void> stop() async {
    _playRequestId++;
    await _player.stop();
    _currentAlbum = null;
    _currentQueue = const [];
    queue.add(const []);
    mediaItem.add(null);
    _emitState(const BurnPlaybackState());
    await super.stop();
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    for (final sub in _subscriptions) {
      await sub.cancel();
    }
    _subscriptions.clear();
    await _player.dispose();
    await _stateController.close();
  }

  void _broadcastAudioServiceState(PlaybackEvent event) {
    final playing = _player.playing;
    playbackState.add(
      playbackState.value.copyWith(
        controls: [
          MediaControl.skipToPrevious,
          if (playing) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
          MediaControl.stop,
        ],
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
          MediaAction.skipToNext,
          MediaAction.skipToPrevious,
        },
        androidCompactActionIndices: const [0, 1, 2],
        processingState: switch (_player.processingState) {
          ProcessingState.idle => AudioProcessingState.idle,
          ProcessingState.loading => AudioProcessingState.loading,
          ProcessingState.buffering => AudioProcessingState.buffering,
          ProcessingState.ready => AudioProcessingState.ready,
          ProcessingState.completed => AudioProcessingState.completed,
        },
        playing: playing,
        updatePosition: _player.position,
        bufferedPosition: _player.bufferedPosition,
        speed: _player.speed,
        queueIndex: event.currentIndex,
      ),
    );
  }

  PlaybackStatus _mapStatus(PlayerState playerState) {
    if (_currentAlbum == null || _currentQueue.isEmpty) {
      return PlaybackStatus.idle;
    }
    return switch (playerState.processingState) {
      ProcessingState.idle => PlaybackStatus.idle,
      ProcessingState.loading || ProcessingState.buffering => PlaybackStatus.loading,
      ProcessingState.completed => PlaybackStatus.completed,
      ProcessingState.ready =>
        playerState.playing ? PlaybackStatus.playing : PlaybackStatus.paused,
    };
  }

  void _emitState(BurnPlaybackState next) {
    _currentState = next;
    if (!_disposed && !_stateController.isClosed) {
      _stateController.add(next);
    }
  }
}

/// Pure-Dart in-memory [PlaybackController] for widget/unit tests and fallback
/// environments where native ExoPlayer/AVFoundation is unavailable.
class InMemoryPlaybackController implements PlaybackController {
  final StreamController<BurnPlaybackState> _controller =
      StreamController<BurnPlaybackState>.broadcast();
  BurnPlaybackState _state = const BurnPlaybackState();

  @override
  BurnPlaybackState get currentState => _state;

  @override
  Stream<BurnPlaybackState> get stateStream async* {
    yield _state;
    yield* _controller.stream;
  }

  void _emit(BurnPlaybackState next) {
    _state = next;
    if (!_controller.isClosed) {
      _controller.add(next);
    }
  }

  @override
  Future<void> playAlbum(
    AlbumDetail detail, {
    int initialTrackIndex = 0,
  }) async {
    final ordered = orderAlbumTracksForQueue(detail.tracks);
    if (ordered.isEmpty) return;
    final idx = initialTrackIndex.clamp(0, ordered.length - 1);
    _emit(
      BurnPlaybackState(
        status: PlaybackStatus.playing,
        album: detail.album,
        queue: ordered,
        currentIndex: idx,
        position: Duration.zero,
        bufferedPosition: ordered[idx].duration,
        duration: ordered[idx].duration,
      ),
    );
  }

  @override
  Future<void> playPlaylist(
    PlaylistDetail detail, {
    int initialTrackIndex = 0,
  }) async {
    if (detail.entries.isEmpty) return;
    final idx = initialTrackIndex.clamp(0, detail.entries.length - 1);
    final tracks = detail.entries.map((e) => e.track).toList(growable: false);
    final displayAlbum = Album(
      id: 'playlist:${detail.playlist.id}',
      artistId: 'playlist',
      artistName: '${detail.entries.length} songs • Playlist',
      title: detail.playlist.name,
      coverPath: detail.playlist.coverPath ?? detail.entries.first.coverPath,
      sourceType: AlbumSourceType.custom,
      contentFingerprint: 'playlist:${detail.playlist.id}',
      totalBytes: tracks.fold(0, (sum, t) => sum + t.fileSizeBytes),
      createdAt: detail.playlist.createdAt,
      trackCount: tracks.length,
    );
    _emit(
      BurnPlaybackState(
        status: PlaybackStatus.playing,
        album: displayAlbum,
        queue: tracks,
        currentIndex: idx,
        position: Duration.zero,
        bufferedPosition: tracks[idx].duration,
        duration: tracks[idx].duration,
      ),
    );
  }

  @override
  Future<void> play() async {
    if (!currentState.hasTrack) return;
    _emit(currentState.copyWith(status: PlaybackStatus.playing));
  }

  @override
  Future<void> pause() async {
    if (!currentState.hasTrack) return;
    _emit(currentState.copyWith(status: PlaybackStatus.paused));
  }

  @override
  Future<void> togglePlayPause() => currentState.isPlaying ? pause() : play();

  @override
  Future<void> seek(Duration position) async {
    if (!currentState.hasTrack) return;
    final maxDur = currentState.duration;
    final clamped = position < Duration.zero
        ? Duration.zero
        : (maxDur > Duration.zero && position > maxDur ? maxDur : position);
    _emit(currentState.copyWith(position: clamped));
  }

  @override
  Future<void> skipToNext() async {
    if (!currentState.hasNext) return;
    final nextIdx = currentState.currentIndex + 1;
    final track = currentState.queue[nextIdx];
    _emit(
      currentState.copyWith(
        currentIndex: nextIdx,
        position: Duration.zero,
        duration: track.duration,
        bufferedPosition: track.duration,
      ),
    );
  }

  @override
  Future<void> skipToPrevious() async {
    if (!currentState.hasTrack) return;
    if (currentState.position > const Duration(seconds: 3) ||
        currentState.currentIndex == 0) {
      _emit(currentState.copyWith(position: Duration.zero));
      return;
    }
    final prevIdx = currentState.currentIndex - 1;
    final track = currentState.queue[prevIdx];
    _emit(
      currentState.copyWith(
        currentIndex: prevIdx,
        position: Duration.zero,
        duration: track.duration,
        bufferedPosition: track.duration,
      ),
    );
  }

  @override
  Future<void> skipToQueueIndex(int index) async {
    if (index < 0 || index >= currentState.queue.length) return;
    final track = currentState.queue[index];
    _emit(
      currentState.copyWith(
        status: PlaybackStatus.playing,
        currentIndex: index,
        position: Duration.zero,
        duration: track.duration,
        bufferedPosition: track.duration,
      ),
    );
  }

  @override
  Future<void> stop() async {
    _emit(const BurnPlaybackState());
  }

  Future<void> dispose() => _controller.close();
}
