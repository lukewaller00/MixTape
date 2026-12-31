import 'package:burn_transport/burn_transport.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/db/app_database.dart';
import '../core/db/drift_repositories.dart';
import '../core/models/models.dart';
import '../core/storage/library_storage.dart';
import '../features/import/audio_import_service.dart';
import '../features/import/sample_album_generator.dart';
import '../features/lyrics/data/lyrics_service.dart';
import '../features/lyrics/domain/lyrics_models.dart';
import '../features/player/data/burn_audio_handler.dart';
import '../features/player/domain/playback_state.dart';
import '../features/studio/data/audio_studio_service.dart';
import '../features/studio/data/custom_album_builder_service.dart';

/// Singleton native Pigeon transport client (overrideable with a mock/fake in tests).
final burnTransportClientProvider = Provider<BurnTransportClient>((ref) {
  final plugin = BurnTransportPlugin();
  ref.onDispose(() {
    plugin.dispose();
  });
  return plugin;
});

/// Top-level Drift database provider. Overridden in `main.dart` with the
/// initialized instance (or `AppDatabase.memory()` in tests).
final appDatabaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase.openDefault();
  ref.onDispose(() {
    db.close();
  });
  return db;
});

/// Sandboxed `library/` + `incoming/` storage provider. Must be overridden in
/// `main.dart` (after `LibraryStorage.openDefault()`) or in tests.
final libraryStorageProvider = Provider<LibraryStorage>((ref) {
  throw UnimplementedError(
    'libraryStorageProvider must be overridden during app bootstrap or in tests.',
  );
});

/// Persisted local preferences repository (`app_settings`).
final settingsRepositoryProvider = Provider<SettingsRepository>((ref) {
  return DriftSettingsRepository(ref.watch(appDatabaseProvider));
});

/// Reactive stream of [AppSettings].
final settingsProvider = StreamProvider<AppSettings>((ref) {
  return ref.watch(settingsRepositoryProvider).watch();
});

/// Drift-backed [LibraryRepository].
final libraryRepositoryProvider = Provider<LibraryRepository>((ref) {
  return DriftLibraryRepository(
    db: ref.watch(appDatabaseProvider),
    storage: ref.watch(libraryStorageProvider),
    settings: ref.watch(settingsRepositoryProvider),
  );
});

/// Drift-backed [TransferSessionRepository].
final transferSessionRepositoryProvider =
    Provider<TransferSessionRepository>((ref) {
  return DriftTransferSessionRepository(ref.watch(appDatabaseProvider));
});

/// Reactive A–Z artist CD shelf sections (`A`–`Z`, then `#`).
final shelfSectionsProvider = StreamProvider<List<ArtistShelfSection>>((ref) {
  return ref.watch(libraryRepositoryProvider).watchShelf();
});

/// Reactive album detail (artist + album + ordered tracks) for [albumId].
final albumDetailProvider =
    StreamProvider.family<AlbumDetail?, String>((ref, albumId) {
  return ref.watch(libraryRepositoryProvider).watchAlbum(albumId);
});

/// Reactive count of total committed albums in the library.
final albumCountProvider = StreamProvider<int>((ref) {
  return ref.watch(libraryRepositoryProvider).watchAlbumCount();
});

/// Reactive flag indicating whether any sample demo albums are installed.
final hasSampleAlbumsProvider = StreamProvider<bool>((ref) {
  return ref.watch(libraryRepositoryProvider).watchHasSampleAlbums();
});

/// Reactive list of persisted transfer sessions (for Resume banner / history).
final transferSessionsProvider =
    StreamProvider<List<TransferSessionRecord>>((ref) {
  return ref.watch(transferSessionRepositoryProvider).watchAll();
});

/// Built-in on-device WAV + PNG sample album generator (`docs/ARCHITECTURE.md` §8).
final sampleAlbumGeneratorProvider = Provider<SampleAlbumGenerator>((ref) {
  return SampleAlbumGenerator(
    libraryRepository: ref.watch(libraryRepositoryProvider),
    storage: ref.watch(libraryStorageProvider),
  );
});

/// Local files / SAF folder / ZIP audio importer.
final albumImportServiceProvider = Provider<AudioImportService>((ref) {
  return AudioImportService(
    libraryRepository: ref.watch(libraryRepositoryProvider),
    storage: ref.watch(libraryStorageProvider),
  );
});

/// Singleton audio playback controller (`BurnAudioHandler` in production,
/// `InMemoryPlaybackController` overrideable in tests).
final playbackControllerProvider = Provider<PlaybackController>((ref) {
  final controller = InMemoryPlaybackController();
  ref.onDispose(() {
    controller.dispose();
  });
  return controller;
});

/// Reactive audio playback state stream driving the mini-player bar and
/// spinning-disc Now Playing screen.
final playbackStateProvider = StreamProvider<BurnPlaybackState>((ref) {
  final controller = ref.watch(playbackControllerProvider);
  return controller.stateStream;
});

/// Drift-backed [PlaylistRepository] (`playlists` + `playlist_tracks`, v1.1).
final playlistRepositoryProvider = Provider<PlaylistRepository>((ref) {
  return DriftPlaylistRepository(ref.watch(appDatabaseProvider));
});

/// Reactive list of cross-album user playlists.
final playlistsProvider = StreamProvider<List<Playlist>>((ref) {
  return ref.watch(playlistRepositoryProvider).watchPlaylists();
});

/// Reactive detail (playlist + ordered cross-album tracks) for [playlistId].
final playlistDetailProvider =
    StreamProvider.family<PlaylistDetail?, String>((ref, playlistId) {
  return ref.watch(playlistRepositoryProvider).watchPlaylist(playlistId);
});

/// Audio Splicer & FX DSP service (native MediaCodec/AVFoundation + WAV fallback).
final audioStudioServiceProvider = Provider<AudioStudioService>((ref) {
  return AudioStudioService(
    storage: ref.watch(libraryStorageProvider),
    transportClient: ref.watch(burnTransportClientProvider),
  );
});

/// Custom Album builder strictly accepting external/downloaded/spliced files.
final customAlbumBuilderServiceProvider =
    Provider<CustomAlbumBuilderService>((ref) {
  return CustomAlbumBuilderService(
    libraryRepository: ref.watch(libraryRepositoryProvider),
    storage: ref.watch(libraryStorageProvider),
  );
});

/// LRCLIB-backed local `.lrc` lyrics downloader, store, and reactive watcher.
final lyricsServiceProvider = Provider<LyricsService>((ref) {
  final service = LyricsService(storage: ref.watch(libraryStorageProvider));
  ref.onDispose(service.dispose);
  return service;
});

/// Reactive synced/plain lyrics for a single track.
final trackLyricsProvider = StreamProvider.family<
    TrackLyrics?, ({String albumId, String trackId})>((ref, key) {
  return ref
      .watch(lyricsServiceProvider)
      .watchTrackLyrics(key.albumId, key.trackId);
});

/// Reactive set of track IDs inside an album that have saved `.lrc` lyrics.
final albumLyricsTrackIdsProvider =
    StreamProvider.family<Set<String>, String>((ref, albumId) {
  return ref.watch(lyricsServiceProvider).watchAlbumTracksWithLyrics(albumId);
});
