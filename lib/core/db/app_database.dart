import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'tables.dart';

part 'app_database.g.dart';

@DriftDatabase(
  tables: [
    Artists,
    Albums,
    Tracks,
    TransferSessions,
    AppSettingsTable,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.e);

  /// Opens the persistent production SQLite database inside the app's
  /// Application Support directory.
  factory AppDatabase.openDefault() {
    return AppDatabase(
      LazyDatabase(() async {
        final supportDir = await getApplicationSupportDirectory();
        final dbFile = File(p.join(supportDir.path, 'burndrop.sqlite'));
        return NativeDatabase.createInBackground(dbFile);
      }),
    );
  }

  /// Opens an in-memory SQLite database for deterministic unit/integration tests.
  factory AppDatabase.memory() {
    return AppDatabase(NativeDatabase.memory());
  }

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onCreate: (m) async {
          await m.createAll();
        },
        beforeOpen: (details) async {
          await customStatement('PRAGMA foreign_keys = ON');
          await customStatement('PRAGMA journal_mode = WAL');
        },
      );
}
