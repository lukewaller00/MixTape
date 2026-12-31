import 'dart:io';
import 'dart:typed_data';

import 'package:burndrop/core/db/app_database.dart';
import 'package:burndrop/core/db/drift_repositories.dart';
import 'package:burndrop/core/storage/library_storage.dart';
import 'package:burndrop/features/import/audio_import_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Minimal valid 1-second 44.1 kHz 16-bit mono PCM WAV generator.
Uint8List _minimalWavBytes({int durationSec = 1}) {
  const sampleRate = 44100;
  const numChannels = 1;
  const bitsPerSample = 16;
  const byteRate = sampleRate * numChannels * (bitsPerSample ~/ 8);
  final dataSize = byteRate * durationSec;
  final out = ByteData(44 + dataSize);
  final bytes = out.buffer.asUint8List();

  bytes.setRange(0, 4, 'RIFF'.codeUnits);
  out.setUint32(4, 36 + dataSize, Endian.little);
  bytes.setRange(8, 12, 'WAVE'.codeUnits);
  bytes.setRange(12, 16, 'fmt '.codeUnits);
  out.setUint32(16, 16, Endian.little);
  out.setUint16(20, 1, Endian.little);
  out.setUint16(22, numChannels, Endian.little);
  out.setUint32(24, sampleRate, Endian.little);
  out.setUint32(28, byteRate, Endian.little);
  out.setUint16(32, numChannels * (bitsPerSample ~/ 8), Endian.little);
  out.setUint16(34, bitsPerSample, Endian.little);
  bytes.setRange(36, 40, 'data'.codeUnits);
  out.setUint32(40, dataSize, Endian.little);
  return bytes;
}

/// Minimal valid 1×1 PNG image.
final Uint8List _tinyPng = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, //
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, //
  0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53, 0xDE, //
  0x00, 0x00, 0x00, 0x0C, 0x49, 0x44, 0x41, 0x54, //
  0x08, 0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00, 0x00, //
  0x03, 0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D, 0xB0, //
  0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, //
  0xAE, 0x42, 0x60, 0x82,
]);

void main() {
  late Directory tempRoot;
  late LibraryStorage storage;
  late AppDatabase db;
  late DriftLibraryRepository libraryRepo;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('burndrop_saf_test_');
    storage = LibraryStorage(
      libraryRoot: Directory(p.join(tempRoot.path, 'library')),
      incomingRoot: Directory(p.join(tempRoot.path, 'incoming')),
      freeDiskSpaceChecker: (_) async => 10 * 1024 * 1024 * 1024,
    );
    await storage.ensureRootDirectories();
    db = AppDatabase.memory();
    libraryRepo = DriftLibraryRepository(
      db: db,
      storage: storage,
      settings: DriftSettingsRepository(db),
    );
  });

  tearDown(() async {
    await db.close();
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  test('pickAndImportDirectory commits SAF-staged album with special chars and cleans staging', () async {
    const folderName =
        'JPEGMAFIA - I LAY DOWN MY LIFE FOR YOU (2024) [24Bit-44.1kHz] FLAC [PMEDIA] ⭐️';
    String? seenStagingDir;

    final service = AudioImportService(
      libraryRepository: libraryRepo,
      storage: storage,
      safDirectoryPicker: (stagingDirPath) async {
        seenStagingDir = stagingDirPath;
        final albumDir = Directory(p.join(stagingDirPath, folderName));
        await albumDir.create(recursive: true);

        final track1 = File(p.join(albumDir.path, '01 - i scream this in the mirror.wav'));
        final track2 = File(p.join(albumDir.path, '02 - SIN MIEDO.wav'));
        final cover = File(p.join(albumDir.path, 'cover.png'));
        await track1.writeAsBytes(_minimalWavBytes());
        await track2.writeAsBytes(_minimalWavBytes());
        await cover.writeAsBytes(_tinyPng);

        return SafPickedDirectory(
          cancelled: false,
          folderName: folderName,
          audioPaths: [track1.path, track2.path],
          skippedUnsupported: 1,
        );
      },
    );

    final result = await service.pickAndImportDirectory();
    expect(result.cancelled, isFalse);
    expect(result.importedAlbums.length, 1);
    expect(result.skippedUnsupportedFiles, 1);

    final album = result.importedAlbums.single;
    expect(album.artistName, 'JPEGMAFIA');
    expect(
      album.title,
      'I LAY DOWN MY LIFE FOR YOU (2024) [24Bit-44.1kHz] FLAC [PMEDIA] ⭐️',
    );
    expect(album.trackCount, 2);
    expect(album.coverPath, isNotNull);

    final detail = await libraryRepo.getAlbum(album.id);
    expect(detail, isNotNull);
    expect(detail!.tracks.length, 2);
    expect(await storage.resolveLibraryFile(album.coverPath!).exists(), isTrue);

    // Temporary SAF staging directory must be cleaned up.
    expect(seenStagingDir, isNotNull);
    expect(await Directory(seenStagingDir!).exists(), isFalse);
  });

  test('pickAndImportDirectory cleans staging on cancel and empty folder', () async {
    String? cancelledStaging;
    final cancelService = AudioImportService(
      libraryRepository: libraryRepo,
      storage: storage,
      safDirectoryPicker: (stagingDirPath) async {
        cancelledStaging = stagingDirPath;
        return const SafPickedDirectory(cancelled: true);
      },
    );
    final cancelRes = await cancelService.pickAndImportDirectory();
    expect(cancelRes.cancelled, isTrue);
    expect(await Directory(cancelledStaging!).exists(), isFalse);

    String? emptyStaging;
    final emptyService = AudioImportService(
      libraryRepository: libraryRepo,
      storage: storage,
      safDirectoryPicker: (stagingDirPath) async {
        emptyStaging = stagingDirPath;
        return const SafPickedDirectory(
          cancelled: false,
          folderName: 'Empty Folder',
          audioPaths: [],
          skippedUnsupported: 3,
        );
      },
    );
    final emptyRes = await emptyService.pickAndImportDirectory();
    expect(emptyRes.cancelled, isFalse);
    expect(emptyRes.importedAlbums, isEmpty);
    expect(emptyRes.skippedUnsupportedFiles, 3);
    expect(
      emptyRes.warnings.single,
      'No supported DRM-free audio files found in "Empty Folder".',
    );
    expect(await Directory(emptyStaging!).exists(), isFalse);
  });
}
