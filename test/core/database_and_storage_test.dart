import 'dart:io';
import 'dart:typed_data';

import 'package:burndrop/core/db/app_database.dart';
import 'package:burndrop/core/db/drift_repositories.dart';
import 'package:burndrop/core/models/models.dart';
import 'package:burndrop/core/storage/library_storage.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

Future<StagedAlbumCommit> _buildStagedAlbum({
  required LibraryStorage storage,
  required String stagingName,
  required String artistName,
  required String albumTitle,
  int? releaseYear,
  String? burnedFromName,
  bool isSample = false,
  DuplicatePolicy duplicatePolicy = DuplicatePolicy.keepBoth,
  String? replaceAlbumId,
  String? transferSessionId,
  List<(int disc, int track, String title, String content)> tracks = const [
    (1, 1, 'Opening Track', 'audio-bytes-track-1'),
    (1, 2, 'Second Track', 'audio-bytes-track-2'),
  ],
}) async {
  final dir = await storage.createStagingDir(stagingName);
  // Minimal valid PNG header for cover.
  final coverBytes = Uint8List.fromList([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x00,
  ]);
  await File(p.join(dir.path, 'cover.part')).writeAsBytes(coverBytes, flush: true);

  final stagedTracks = <StagedTrack>[];
  for (var i = 0; i < tracks.length; i++) {
    final (disc, num, title, content) = tracks[i];
    final bytes = Uint8List.fromList(content.codeUnits);
    final file = File(p.join(dir.path, 'tracks', '$i.part'));
    await file.writeAsBytes(bytes, flush: true);
    stagedTracks.add(
      StagedTrack(
        stagedRelativePath: 'tracks/$i.part',
        originalFilename: '../../evil/../$title.wav',
        title: title,
        mimeType: 'audio/wav',
        fileSizeBytes: bytes.length,
        sha256: crypto.sha256.convert(bytes).toString(),
        discNumber: disc,
        trackNumber: num,
        durationMs: 12000,
      ),
    );
  }

  return StagedAlbumCommit(
    stagingDirPath: dir.path,
    artistName: artistName,
    albumTitle: albumTitle,
    releaseYear: releaseYear,
    coverStagedRelativePath: 'cover.part',
    coverExtension: 'png',
    burnedFromName: burnedFromName,
    isSample: isSample,
    tracks: stagedTracks,
    duplicatePolicy: duplicatePolicy,
    replaceAlbumId: replaceAlbumId,
    transferSessionId: transferSessionId,
  );
}

void main() {
  late Directory tempRoot;
  late LibraryStorage storage;
  late AppDatabase db;
  late DriftSettingsRepository settingsRepo;
  late DriftLibraryRepository libraryRepo;
  late DriftTransferSessionRepository sessionRepo;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('burndrop_core_test_');
    storage = LibraryStorage(
      libraryRoot: Directory(p.join(tempRoot.path, 'library')),
      incomingRoot: Directory(p.join(tempRoot.path, 'incoming')),
      freeDiskSpaceChecker: (_) async => 10 * 1024 * 1024 * 1024, // 10 GiB
    );
    await storage.ensureRootDirectories();
    db = AppDatabase.memory();
    settingsRepo = DriftSettingsRepository(db);
    libraryRepo = DriftLibraryRepository(
      db: db,
      storage: storage,
      settings: settingsRepo,
    );
    sessionRepo = DriftTransferSessionRepository(db);
  });

  tearDown(() async {
    await db.close();
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  test('atomic commit stores POSIX relative paths, sanitized filenames, and cleans staging', () async {
    final commit = await _buildStagedAlbum(
      storage: storage,
      stagingName: 'stage-1',
      artistName: 'Björkholm Trio',
      albumTitle: 'Nordic Static',
      releaseYear: 2004,
      burnedFromName: "Maya's Pixel",
    );

    final album = await libraryRepo.commitStagedAlbum(commit);
    expect(album.isBurnedCd, isTrue);
    expect(album.burnedFromName, "Maya's Pixel");
    expect(album.coverPath, '${album.id}/cover.png');
    expect(await storage.resolveLibraryFile(album.coverPath!).exists(), isTrue);
    expect(await Directory(commit.stagingDirPath).exists(), isFalse);

    final detail = await libraryRepo.getAlbum(album.id);
    expect(detail, isNotNull);
    expect(detail!.tracks.length, 2);
    expect(
      detail.tracks[0].filePath,
      '${album.id}/tracks/01_01_opening_track.wav',
    );
    expect(
      await storage.resolveLibraryFile(detail.tracks[0].filePath).exists(),
      isTrue,
    );
  });

  test('rolls back promoted library directory when DB transaction throws', () async {
    final failingRepo = DriftLibraryRepository(
      db: db,
      storage: storage,
      settings: settingsRepo,
      beforeCommitHook: () async => throw StateError('simulated DB crash'),
    );

    final commit = await _buildStagedAlbum(
      storage: storage,
      stagingName: 'stage-rollback',
      artistName: 'Analog Drift',
      albumTitle: 'Should Roll Back',
    );

    await expectLater(
      failingRepo.commitStagedAlbum(commit),
      throwsA(isA<StateError>()),
    );

    // Zero albums in DB and zero orphan directories in library/.
    final shelf = await libraryRepo.watchShelf().first;
    expect(shelf, isEmpty);
    final libraryEntries = await storage.libraryRoot.list().toList();
    expect(libraryEntries, isEmpty);

    // Staged files under incoming/<session>/ MUST remain intact for retry!
    expect(await File(p.join(commit.stagingDirPath, 'cover.part')).exists(), isTrue);
    expect(await File(p.join(commit.stagingDirPath, 'tracks', '0.part')).exists(), isTrue);
    expect(await File(p.join(commit.stagingDirPath, 'tracks', '1.part')).exists(), isTrue);

    // Retrying the exact same staged commit on the healthy repo succeeds cleanly.
    final retried = await libraryRepo.commitStagedAlbum(commit);
    expect(retried.title, 'Should Roll Back');
    expect(await Directory(commit.stagingDirPath).exists(), isFalse);
  });

  test('rejects SHA-256 mismatch with zero files committed to library', () async {
    final commit = await _buildStagedAlbum(
      storage: storage,
      stagingName: 'stage-corrupt',
      artistName: 'Corrupt Artist',
      albumTitle: 'Tampered',
    );
    // Tamper with staged track file after hash was computed.
    await File(p.join(commit.stagingDirPath, 'tracks', '0.part'))
        .writeAsString('CORRUPTED-AUDIO-BYTES', flush: true);

    await expectLater(
      libraryRepo.commitStagedAlbum(commit),
      throwsA(isA<StagedIntegrityException>()),
    );

    expect(await libraryRepo.watchShelf().first, isEmpty);
    expect(await storage.libraryRoot.list().toList(), isEmpty);
  });

  test('rejects path-traversal relative paths and low disk space', () async {
    expect(
      () => storage.resolveLibraryFile('../secrets.txt'),
      throwsA(isA<StorageSecurityException>()),
    );
    expect(
      () => storage.resolveLibraryFile('album/../../etc/passwd'),
      throwsA(isA<StorageSecurityException>()),
    );
    expect(
      () => storage.resolveLibraryFile(r'album\tracks\01.wav'),
      throwsA(isA<StorageSecurityException>()),
    );
    expect(
      () => storage.resolveLibraryFile('/etc/passwd'),
      throwsA(isA<StorageSecurityException>()),
    );
    await expectLater(
      storage.deleteStagingPath(storage.libraryRoot.path),
      throwsA(isA<StorageSecurityException>()),
    );
    await expectLater(
      storage.deleteStagingPath(storage.incomingRoot.path),
      throwsA(isA<StorageSecurityException>()),
    );

    final lowSpaceStorage = LibraryStorage(
      libraryRoot: storage.libraryRoot,
      incomingRoot: storage.incomingRoot,
      freeDiskSpaceChecker: (_) async => 10 * 1024 * 1024, // only 10 MiB
    );
    await expectLater(
      lowSpaceStorage.assertEnoughDiskSpace(1024),
      throwsA(isA<InsufficientStorageException>()),
    );
  });

  test('deterministic A-Z shelf ordering, # at bottom, and live Ignore-The rebuild', () async {
    await libraryRepo.commitStagedAlbum(
      await _buildStagedAlbum(
        storage: storage,
        stagingName: 's-2pac',
        artistName: '2Pac',
        albumTitle: 'All Eyez',
        releaseYear: 1996,
      ),
    );
    await libraryRepo.commitStagedAlbum(
      await _buildStagedAlbum(
        storage: storage,
        stagingName: 's-radiohead',
        artistName: 'Radiohead',
        albumTitle: 'OK Computer',
        releaseYear: 1997,
      ),
    );
    await libraryRepo.commitStagedAlbum(
      await _buildStagedAlbum(
        storage: storage,
        stagingName: 's-midnight',
        artistName: 'The Midnight Press',
        albumTitle: 'Late Night FM',
        releaseYear: 2019,
      ),
    );
    await libraryRepo.commitStagedAlbum(
      await _buildStagedAlbum(
        storage: storage,
        stagingName: 's-analog-b',
        artistName: 'Analog Drift',
        albumTitle: 'Zeta Tape',
        releaseYear: null,
      ),
    );
    await libraryRepo.commitStagedAlbum(
      await _buildStagedAlbum(
        storage: storage,
        stagingName: 's-analog-a',
        artistName: 'Analog Drift',
        albumTitle: 'Cassette Horizons',
        releaseYear: 1998,
      ),
    );

    // Default ignore_leading_the = true: Analog Drift (A), The Midnight Press (M), Radiohead (R), 2Pac (#)
    var sections = await libraryRepo.watchShelf().first;
    expect(
      sections.map((s) => s.artist.name).toList(),
      ['Analog Drift', 'The Midnight Press', 'Radiohead', '2Pac'],
    );
    expect(sections.map((s) => s.letter).toList(), ['A', 'M', 'R', '#']);
    // Within Analog Drift: dated 1998 precedes null year (COALESCE(year, 9999))
    expect(
      sections.first.albums.map((a) => a.title).toList(),
      ['Cassette Horizons', 'Zeta Tape'],
    );

    // Toggle ignore_leading_the = false: The Midnight Press moves to T (after Radiohead!)
    await settingsRepo.setIgnoreLeadingThe(false);
    sections = await libraryRepo.watchShelf().first;
    expect(
      sections.map((s) => s.artist.name).toList(),
      ['Analog Drift', 'Radiohead', 'The Midnight Press', '2Pac'],
    );
    expect(sections.map((s) => s.letter).toList(), ['A', 'R', 'T', '#']);
  });

  test('duplicate replace swaps album atomically and deletes old files', () async {
    final first = await libraryRepo.commitStagedAlbum(
      await _buildStagedAlbum(
        storage: storage,
        stagingName: 'dup-1',
        artistName: 'Zero Signal',
        albumTitle: 'Subway Dubs',
      ),
    );
    expect(await storage.resolveAlbumDirectory(first.id).exists(), isTrue);

    final replacement = await libraryRepo.commitStagedAlbum(
      await _buildStagedAlbum(
        storage: storage,
        stagingName: 'dup-2',
        artistName: 'Zero Signal',
        albumTitle: 'Subway Dubs',
        burnedFromName: 'Friend Pixel',
        duplicatePolicy: DuplicatePolicy.replace,
        replaceAlbumId: first.id,
      ),
    );

    expect(replacement.id, isNot(first.id));
    expect(replacement.isBurnedCd, isTrue);
    expect(await libraryRepo.getAlbum(first.id), isNull);
    expect(await storage.resolveAlbumDirectory(first.id).exists(), isFalse);
    expect(await storage.resolveAlbumDirectory(replacement.id).exists(), isTrue);
  });

  test('startup GC purges expired staging, .tmp, and orphan library dirs while keeping active resume', () async {
    final now = DateTime.now().toUtc();
    final committed = await libraryRepo.commitStagedAlbum(
      await _buildStagedAlbum(
        storage: storage,
        stagingName: 'gc-commit',
        artistName: 'Analog Drift',
        albumTitle: 'Kept Album',
      ),
    );

    // Active resumable session
    await storage.createStagingDir('active-session');
    await sessionRepo.upsert(
      TransferSessionRecord(
        sessionId: 'active-session',
        direction: TransferDirection.receive,
        albumTitle: 'Resumable',
        state: TransferSessionStates.pausedResumable,
        stagingDir: 'active-session',
        createdAt: now,
        updatedAt: now,
        expiresAt: now.add(const Duration(hours: 12)),
      ),
    );

    // Expired session + orphan staging + orphan library + .tmp dir
    await storage.createStagingDir('expired-session');
    await sessionRepo.upsert(
      TransferSessionRecord(
        sessionId: 'expired-session',
        direction: TransferDirection.receive,
        albumTitle: 'Old',
        state: TransferSessionStates.pausedResumable,
        stagingDir: 'expired-session',
        createdAt: now.subtract(const Duration(hours: 30)),
        updatedAt: now.subtract(const Duration(hours: 25)),
        expiresAt: now.subtract(const Duration(hours: 1)),
      ),
    );
    await storage.createStagingDir('untracked-staging');
    await Directory(p.join(storage.libraryRoot.path, 'dead.tmp')).create();
    await Directory(p.join(storage.libraryRoot.path, 'orphan-album')).create();

    final report = await runBurnDropStartupGc(
      storage: storage,
      libraryRepo: libraryRepo,
      sessionRepo: sessionRepo,
      now: now,
    );

    expect(report.removedStagingDirs, 2);
    expect(report.removedTempLibraryDirs, 1);
    expect(report.removedOrphanAlbumDirs, 1);

    expect(
      await Directory(p.join(storage.incomingRoot.path, 'active-session')).exists(),
      isTrue,
    );
    expect(
      await storage.resolveAlbumDirectory(committed.id).exists(),
      isTrue,
    );
    expect(await sessionRepo.get('expired-session'), isNull);
    expect(await sessionRepo.get('active-session'), isNotNull);
  });
}
