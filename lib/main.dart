import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/app.dart';
import 'app/providers.dart';
import 'core/db/app_database.dart';
import 'core/db/drift_repositories.dart';
import 'core/storage/library_storage.dart';
import 'features/player/data/burn_audio_handler.dart';
import 'features/player/domain/playback_state.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final storage = await LibraryStorage.openDefault();
  final db = AppDatabase.openDefault();
  final settingsRepo = DriftSettingsRepository(db);
  final libraryRepo = DriftLibraryRepository(
    db: db,
    storage: storage,
    settings: settingsRepo,
  );
  final sessionRepo = DriftTransferSessionRepository(db);

  // Complete startup GC before launching UI so active sample/import staging
  // folders can never race with an in-flight cleanup sweep.
  try {
    await runBurnDropStartupGc(
      storage: storage,
      libraryRepo: libraryRepo,
      sessionRepo: sessionRepo,
    ).timeout(const Duration(seconds: 3));
  } catch (_) {}

  // Initialize audio_service + just_audio singleton handler with safe fallback
  // if running on an unsupported host environment.
  PlaybackController playbackController;
  try {
    playbackController = await BurnAudioHandler.init(storage: storage);
  } catch (_) {
    playbackController = InMemoryPlaybackController();
  }

  runApp(
    ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        libraryStorageProvider.overrideWithValue(storage),
        playbackControllerProvider.overrideWithValue(playbackController),
      ],
      child: const BurnDropApp(),
    ),
  );
}
