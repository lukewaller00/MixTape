import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:burndrop/core/db/app_database.dart';
import 'package:burndrop/core/db/drift_repositories.dart';
import 'package:burndrop/core/storage/library_storage.dart';
import 'package:burndrop/features/import/audio_import_service.dart';
import 'package:burndrop/features/import/sample_album_generator.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tempRoot;
  late LibraryStorage storage;
  late AppDatabase db;
  late DriftSettingsRepository settingsRepo;
  late DriftLibraryRepository libraryRepo;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('burndrop_import_test_');
    storage = LibraryStorage(
      libraryRoot: Directory(p.join(tempRoot.path, 'library')),
      incomingRoot: Directory(p.join(tempRoot.path, 'incoming')),
      freeDiskSpaceChecker: (_) async => 10 * 1024 * 1024 * 1024,
    );
    await storage.ensureRootDirectories();
    db = AppDatabase.memory();
    settingsRepo = DriftSettingsRepository(db);
    libraryRepo = DriftLibraryRepository(
      db: db,
      storage: storage,
      settings: settingsRepo,
    );
  });

  tearDown(() async {
    await db.close();
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  group('SampleAlbumGenerator (ARCHITECTURE.md §8)', () {
    test('synthesizes 4 locked WAV+PNG albums, passes validation, is idempotent, and removes cleanly', () async {
      final generator = SampleAlbumGenerator(
        libraryRepository: libraryRepo,
        storage: storage,
      );

      final result = await generator.loadSampleAlbums();
      expect(result.addedCount, 4);
      expect(result.skippedCount, 0);

      // Verify strict A-Z shelf order with ignore_leading_the = true
      final sections = await libraryRepo.watchShelf().first;
      expect(
        sections.map((s) => s.artist.name).toList(),
        ['Analog Drift', 'Björkholm Trio', 'The Midnight Press', 'Zero Signal'],
      );
      expect(sections.map((s) => s.letter).toList(), ['A', 'B', 'M', 'Z']);

      // Verify The Midnight Press burned_cd provenance
      final midnightAlbum = sections[2].albums.single;
      expect(midnightAlbum.title, 'Late Night FM');
      expect(midnightAlbum.isBurnedCd, isTrue);
      expect(midnightAlbum.burnedFromName, "Maya's Pixel");
      expect(midnightAlbum.isSample, isTrue);

      // Validate exact 12s 44.1 kHz 16-bit mono PCM WAV header & size + PNG header
      final detail = await libraryRepo.getAlbum(sections.first.albums.single.id);
      expect(detail, isNotNull);
      expect(detail!.tracks.length, 3);
      for (final track in detail.tracks) {
        final wavFile = storage.resolveLibraryFile(track.filePath);
        expect(await wavFile.exists(), isTrue);
        final bytes = await wavFile.readAsBytes();
        // 44-byte header + 44100 * 12 * 2 PCM bytes = 1,058,444 bytes
        expect(bytes.length, 1058444);
        expect(String.fromCharCodes(bytes.sublist(0, 4)), 'RIFF');
        expect(String.fromCharCodes(bytes.sublist(8, 12)), 'WAVE');
        expect(String.fromCharCodes(bytes.sublist(12, 16)), 'fmt ');
        expect(String.fromCharCodes(bytes.sublist(36, 40)), 'data');
        final bd = ByteData.sublistView(bytes);
        expect(bd.getUint16(20, Endian.little), 1); // PCM
        expect(bd.getUint16(22, Endian.little), 1); // mono
        expect(bd.getUint32(24, Endian.little), 44100);
        expect(bd.getUint16(34, Endian.little), 16);
        expect(bd.getUint32(40, Endian.little), 1058400);
        expect(await LibraryStorage.computeFileSha256(wavFile), track.sha256);
      }

      // Validate generated 256x256 RGB PNG cover art
      final coverFile = storage.resolveLibraryFile(detail.album.coverPath!);
      final png = await coverFile.readAsBytes();
      expect(
        png.sublist(0, 8),
        const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A],
      );
      final ihdr = ByteData.sublistView(png, 16, 29);
      expect(ihdr.getUint32(0, Endian.big), 256);
      expect(ihdr.getUint32(4, Endian.big), 256);
      expect(ihdr.getUint8(8), 8); // 8-bit
      expect(ihdr.getUint8(9), 2); // RGB

      // Strict idempotency: running a second time skips all 4 albums
      final secondRun = await generator.loadSampleAlbums();
      expect(secondRun.addedCount, 0);
      expect(secondRun.skippedCount, 4);
      expect(await libraryRepo.watchAlbumCount().first, 4);

      // Remove sample albums cleans DB + disk
      final removed = await generator.removeSampleAlbums();
      expect(removed, 4);
      expect(await libraryRepo.watchAlbumCount().first, 0);
      expect(await storage.libraryRoot.list().toList(), isEmpty);
    });
  });

  group('AudioImportService', () {
    test('parses folder and filename heuristics cleanly for tagless files', () {
      final h1 = parseFilenameAndFolderHeuristics(
        p.join('music', 'Boards of Canada - Geogaddi', '1-02 Music Is Math.wav'),
      );
      expect(h1.artistName, 'Boards of Canada');
      expect(h1.albumTitle, 'Geogaddi');
      expect(h1.discNumber, 1);
      expect(h1.trackNumber, 2);
      expect(h1.trackTitle, 'Music Is Math');

      final h2 = parseFilenameAndFolderHeuristics(
        p.join('music', 'Demo Tape', '03_Late_Night_Jam.flac'),
      );
      expect(h2.artistName, isNull);
      expect(h2.albumTitle, 'Demo Tape');
      expect(h2.trackNumber, 3);
      expect(h2.trackTitle, 'Late Night Jam');
    });

    test('imports a ZIP album archive while blocking Zip Slip entries', () async {
      final archive = Archive();
      final wav1 = SampleAlbumGenerator.synthesizeWavBytes(
        chordMidi: const [60, 64, 67],
        arpPattern: const [0, 1, 2],
        tempoBpm: 100,
        durationSeconds: 1,
      );
      final wav2 = SampleAlbumGenerator.synthesizeWavBytes(
        chordMidi: const [62, 65, 69],
        arpPattern: const [2, 1, 0],
        tempoBpm: 96,
        durationSeconds: 1,
      );
      final coverPng = SampleAlbumGenerator.synthesizeCoverPngBytes(0);

      archive.addFile(
        ArchiveFile('Daft Duo - Homework/01 - Intro.wav', wav1.length, wav1),
      );
      archive.addFile(
        ArchiveFile('Daft Duo - Homework/02 - Outro.wav', wav2.length, wav2),
      );
      archive.addFile(
        ArchiveFile('Daft Duo - Homework/cover.png', coverPng.length, coverPng),
      );
      // Malicious Zip Slip entry must be blocked safely.
      archive.addFile(
        ArchiveFile('../../escape.wav', wav1.length, wav1),
      );

      final zipPath = p.join(tempRoot.path, 'album.zip');
      await File(zipPath).writeAsBytes(ZipEncoder().encode(archive), flush: true);

      final importer = AudioImportService(
        libraryRepository: libraryRepo,
        storage: storage,
      );
      final result = await importer.importZipFile(zipPath);

      expect(result.importedAlbums.length, 1);
      expect(result.importedAlbums.first.artistName, 'Daft Duo');
      expect(result.importedAlbums.first.title, 'Homework');
      expect(result.importedAlbums.first.trackCount, 2);
      expect(result.importedAlbums.first.coverPath, isNotNull);
      expect(
        result.warnings.any((w) => w.contains('Skipped unsafe ZIP entry')),
        isTrue,
      );

      final detail = await libraryRepo.getAlbum(result.importedAlbums.first.id);
      expect(detail!.tracks.map((t) => t.title).toList(), ['Intro', 'Outro']);
      expect(detail.tracks.first.durationMs, 1000);
    });
  });
}
