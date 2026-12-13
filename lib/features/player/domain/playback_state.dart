import 'package:meta/meta.dart';

import '../../../core/models/library_models.dart';

enum PlaybackStatus {
  idle,
  loading,
  playing,
  paused,
  completed,
  error,
}

/// Reactive UI-facing snapshot of BurnDrop's album-first audio player.
@immutable
class BurnPlaybackState {
  const BurnPlaybackState({
    this.status = PlaybackStatus.idle,
    this.album,
    this.queue = const [],
    this.currentIndex = 0,
    this.position = Duration.zero,
    this.bufferedPosition = Duration.zero,
    this.duration = Duration.zero,
    this.errorMessage,
  });

  final PlaybackStatus status;
  final Album? album;
  final List<Track> queue;
  final int currentIndex;
  final Duration position;
  final Duration bufferedPosition;
  final Duration duration;
  final String? errorMessage;

  bool get hasTrack =>
      album != null &&
      queue.isNotEmpty &&
      currentIndex >= 0 &&
      currentIndex < queue.length;

  Track? get currentTrack => hasTrack ? queue[currentIndex] : null;

  bool get isPlaying => status == PlaybackStatus.playing;
  bool get isLoading => status == PlaybackStatus.loading;
  bool get hasNext => hasTrack && currentIndex + 1 < queue.length;
  bool get hasPrevious => hasTrack && (currentIndex > 0 || position.inSeconds > 3);

  double get progress {
    final totalMs = duration.inMilliseconds;
    if (totalMs <= 0) return 0.0;
    return (position.inMilliseconds / totalMs).clamp(0.0, 1.0);
  }

  BurnPlaybackState copyWith({
    PlaybackStatus? status,
    Album? album,
    bool clearAlbum = false,
    List<Track>? queue,
    int? currentIndex,
    Duration? position,
    Duration? bufferedPosition,
    Duration? duration,
    String? errorMessage,
    bool clearError = false,
  }) =>
      BurnPlaybackState(
        status: status ?? this.status,
        album: clearAlbum ? null : (album ?? this.album),
        queue: queue ?? this.queue,
        currentIndex: currentIndex ?? this.currentIndex,
        position: position ?? this.position,
        bufferedPosition: bufferedPosition ?? this.bufferedPosition,
        duration: duration ?? this.duration,
        errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      );

  @override
  bool operator ==(Object other) =>
      other is BurnPlaybackState &&
      other.status == status &&
      other.album == album &&
      other.currentIndex == currentIndex &&
      other.position == position &&
      other.bufferedPosition == bufferedPosition &&
      other.duration == duration &&
      other.errorMessage == errorMessage &&
      _listEquals(other.queue, queue);

  @override
  int get hashCode => Object.hash(
        status,
        album,
        currentIndex,
        position,
        bufferedPosition,
        duration,
        errorMessage,
        Object.hashAll(queue),
      );
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Abstract playback controller consumed by `@flutter-ui` (`mini-player`,
/// `NowPlayingScreen`, `AlbumDetailScreen`) and implemented by
/// `BurnAudioController` backed by `BurnAudioHandler`.
abstract interface class PlaybackController {
  BurnPlaybackState get currentState;
  Stream<BurnPlaybackState> get stateStream;

  /// Loads [detail]'s ordered tracks (`disc_number ASC, track_number ASC`) and
  /// begins playback at [initialTrackIndex].
  Future<void> playAlbum(AlbumDetail detail, {int initialTrackIndex = 0});

  /// Loads a cross-album [PlaylistDetail] and begins playback at [initialTrackIndex].
  Future<void> playPlaylist(PlaylistDetail detail, {int initialTrackIndex = 0});

  Future<void> play();
  Future<void> pause();
  Future<void> togglePlayPause();
  Future<void> seek(Duration position);
  Future<void> skipToNext();
  Future<void> skipToPrevious();
  Future<void> skipToQueueIndex(int index);
  Future<void> stop();
}
