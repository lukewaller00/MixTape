import 'dart:io';

import 'package:burndrop/app/app.dart';
import 'package:burndrop/app/providers.dart';
import 'package:burndrop/core/db/app_database.dart';
import 'package:burndrop/core/storage/library_storage.dart';
import 'package:burndrop/features/player/data/burn_audio_handler.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;

/// On-device / emulator integration smoke test for Google Pixel verification.
///
/// Run on a connected Google Pixel:
///   `flutter test integration_test/app_test.dart -d <pixel-serial>`
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Pixel on-device smoke: empty shelf -> Load Sample Albums -> A-Z browse -> Album detail -> Play -> Burn & Receive screens',
    (tester) async {
      final tempRoot = await Directory.systemTemp.createTemp('burndrop_it_');
      final storage = LibraryStorage(
        libraryRoot: Directory(p.join(tempRoot.path, 'library')),
        incomingRoot: Directory(p.join(tempRoot.path, 'incoming')),
      );
      await storage.ensureRootDirectories();
      final db = AppDatabase.memory();
      final playback = InMemoryPlaybackController();

      addTearDown(() async {
        await playback.dispose();
        await db.close();
        if (await tempRoot.exists()) {
          await tempRoot.delete(recursive: true);
        }
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            libraryStorageProvider.overrideWithValue(storage),
            playbackControllerProvider.overrideWithValue(playback),
          ],
          child: const BurnDropApp(),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Empty shelf renders with Load Sample Albums CTA
      expect(find.byKey(const Key('empty_load_samples_btn')), findsOneWidget);

      // 2. Tap Load Sample Albums -> synthesizes 4 real WAV + PNG albums
      await tester.tap(find.byKey(const Key('empty_load_samples_btn')));
      await tester.pump(const Duration(milliseconds: 200));
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 250));
        if (find.byKey(const Key('az_cd_shelf_list')).evaluate().isNotEmpty) {
          break;
        }
      }
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('az_cd_shelf_list')), findsOneWidget);
      expect(find.text('Analog Drift'), findsOneWidget);
      expect(find.text('Cassette Horizons'), findsOneWidget);

      // 3. Open Album Detail -> start playback -> verify mini-player
      await tester.tap(find.text('Cassette Horizons'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('album_detail_burn_copy_btn')), findsOneWidget);

      await tester.tap(find.text('Tape Warmup'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('mini_player_bar')), findsOneWidget);

      // 4. Open Burn Copy screen cleanly (handles denied/missing hardware gracefully)
      await tester.tap(find.byKey(const Key('album_detail_burn_copy_btn')));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('BURN COPY'), findsOneWidget);

      await tester.tap(find.byKey(const Key('burn_close_btn')));
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
    },
  );
}
