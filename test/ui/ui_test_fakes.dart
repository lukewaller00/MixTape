import 'dart:async';
import 'dart:io';

import 'package:burndrop/core/models/models.dart';

/// Fast, deterministic in-memory [SettingsRepository] for `testWidgets` without
/// Drift SQLite `FakeAsync` timer deadlocks.
class InMemorySettingsRepository implements SettingsRepository {
  InMemorySettingsRepository({AppSettings initial = const AppSettings()})
      : _current = initial;

  AppSettings _current;
  final _ctrl = StreamController<AppSettings>.broadcast();

  void Function(bool ignoreLeadingThe)? onIgnoreTheChanged;

  @override
  Future<AppSettings> load() async => _current;

  @override
  Stream<AppSettings> watch() async* {
    yield _current;
    yield* _ctrl.stream;
  }

  @override
  Future<void> setIgnoreLeadingThe(bool value) async {
    _current = _current.copyWith(ignoreLeadingThe: value);
    onIgnoreTheChanged?.call(value);
    _ctrl.add(_current);
  }

  @override
  Future<void> setDeviceDisplayName(String displayName) async {
    _current = _current.copyWith(deviceDisplayName: displayName);
    _ctrl.add(_current);
  }

  @override
  Future<void> setBurnSfxEnabled(bool value) async {
    _current = _current.copyWith(burnSfxEnabled: value);
    _ctrl.add(_current);
  }

  void dispose() => unawaited(_ctrl.close());
}

/// Fast, deterministic in-memory [LibraryRepository] mirroring Drift's exact
/// A–Z `sort_key` ordering and reactive streams for widget tests.
class InMemoryLibraryRepository implements LibraryRepository {
  InMemoryLibraryRepository({this.ignoreLeadingThe = true});

  bool ignoreLeadingThe;
  final List<AlbumDetail> _albums = [];
  final _ctrl = StreamController<void>.broadcast();

  void seedAlbums(List<AlbumDetail> details) {
    _albums
      ..clear()
      ..addAll(details);
    _rebuildInMemory();
    _ctrl.add(null);
  }

  void _rebuildInMemory() {
    for (var i = 0; i < _albums.length; i++) {
      final d = _albums[i];
      final newSortKey = computeArtistSortKey(
        d.artist.name,
        ignoreLeadingThe: ignoreLeadingThe,
      );
      _albums[i] = AlbumDetail(
        artist: Artist(
          id: d.artist.id,
          name: d.artist.name,
          sortKey: newSortKey,
          createdAt: d.artist.createdAt,
          albumCount: d.artist.albumCount,
        ),
        album: d.album,
        tracks: d.tracks,
      );
    }
  }

  List<ArtistShelfSection> _computeSections() {
    final byArtist = <String, List<AlbumDetail>>{};
    for (final d in _albums) {
      byArtist.putIfAbsent(d.artist.id, () => []).add(d);
    }
    final sections = <ArtistShelfSection>[];
    for (final group in byArtist.values) {
      final baseArtist = group.first.artist;
      final albums = group.map((g) => g.album).toList()
        ..sort((a, b) {
          final ya = a.releaseYear ?? 9999;
          final yb = b.releaseYear ?? 9999;
          if (ya != yb) return ya.compareTo(yb);
          return a.title.toLowerCase().compareTo(b.title.toLowerCase());
        });
      sections.add(
        ArtistShelfSection(
          artist: Artist(
            id: baseArtist.id,
            name: baseArtist.name,
            sortKey: computeArtistSortKey(
              baseArtist.name,
              ignoreLeadingThe: ignoreLeadingThe,
            ),
            createdAt: baseArtist.createdAt,
            albumCount: albums.length,
          ),
          albums: albums,
        ),
      );
    }
    sections.sort(
      (a, b) => compareArtistSortKeys(
        a.artist.sortKey,
        b.artist.sortKey,
        nameA: a.artist.name,
        nameB: b.artist.name,
        idA: a.artist.id,
        idB: b.artist.id,
      ),
    );
    return sections;
  }

  @override
  Stream<List<ArtistShelfSection>> watchShelf() async* {
    yield _computeSections();
    await for (final _ in _ctrl.stream) {
      yield _computeSections();
    }
  }

  @override
  Stream<AlbumDetail?> watchAlbum(String albumId) async* {
    yield await getAlbum(albumId);
    await for (final _ in _ctrl.stream) {
      yield await getAlbum(albumId);
    }
  }

  @override
  Future<AlbumDetail?> getAlbum(String albumId) async {
    for (final d in _albums) {
      if (d.album.id == albumId) return d;
    }
    return null;
  }

  @override
  Future<List<Album>> findByFingerprint(String fingerprint) async {
    return _albums
        .where((d) => d.album.contentFingerprint == fingerprint)
        .map((d) => d.album)
        .toList();
  }

  @override
  Future<List<Album>> findLikelyDuplicates({
    required String artistName,
    required String albumTitle,
    required int trackCount,
    required int totalBytes,
  }) async =>
      const [];

  @override
  Future<Album> commitStagedAlbum(StagedAlbumCommit commit) async {
    final now = DateTime.now().toUtc();
    final albumId = 'alb-${_albums.length + 1}';
    final artistId = 'art-${computeArtistCanonicalName(commit.artistName)}';
    final artist = Artist(
      id: artistId,
      name: commit.artistName,
      sortKey: computeArtistSortKey(
        commit.artistName,
        ignoreLeadingThe: ignoreLeadingThe,
      ),
      createdAt: now,
      albumCount: 1,
    );
    final album = Album(
      id: albumId,
      artistId: artistId,
      artistName: commit.artistName,
      title: commit.albumTitle,
      releaseYear: commit.releaseYear,
      sourceType:
          commit.isBurnedCd ? AlbumSourceType.burnedCd : AlbumSourceType.imported,
      burnedFromName: commit.burnedFromName,
      burnedAt: commit.burnedAt,
      contentFingerprint: commit.contentFingerprint,
      totalBytes: commit.totalBytes,
      isSample: commit.isSample,
      createdAt: now,
      trackCount: commit.tracks.length,
    );
    final tracks = [
      for (var i = 0; i < commit.tracks.length; i++)
        Track(
          id: '$albumId-t-$i',
          albumId: albumId,
          discNumber: commit.tracks[i].discNumber,
          trackNumber: commit.tracks[i].trackNumber,
          title: commit.tracks[i].title,
          durationMs: commit.tracks[i].durationMs,
          filePath: '$albumId/tracks/$i.wav',
          mimeType: commit.tracks[i].mimeType,
          fileSizeBytes: commit.tracks[i].fileSizeBytes,
          sha256: commit.tracks[i].sha256,
        ),
    ];
    _albums.add(AlbumDetail(album: album, artist: artist, tracks: tracks));
    _ctrl.add(null);
    return album;
  }

  @override
  Future<void> deleteAlbum(String albumId) async {
    _albums.removeWhere((d) => d.album.id == albumId);
    _ctrl.add(null);
  }

  @override
  Future<int> deleteSampleAlbums() async {
    final before = _albums.length;
    _albums.removeWhere((d) => d.album.isSample);
    _ctrl.add(null);
    return before - _albums.length;
  }

  @override
  Future<void> rebuildSortKeys({required bool ignoreLeadingThe}) async {
    this.ignoreLeadingThe = ignoreLeadingThe;
    _rebuildInMemory();
    _ctrl.add(null);
  }

  @override
  Future<AlbumDetail> updateAlbumMetadata(AlbumMetadataUpdate update) async {
    final idx = _albums.indexWhere((d) => d.album.id == update.albumId);
    if (idx < 0) throw StateError('Album not found');
    final cur = _albums[idx];
    final nextArtist = Artist(
      id: cur.artist.id,
      name: update.artistName,
      sortKey: computeArtistSortKey(
        update.artistName,
        ignoreLeadingThe: ignoreLeadingThe,
      ),
      createdAt: cur.artist.createdAt,
      albumCount: cur.artist.albumCount,
    );
    final nextAlbum = Album(
      id: cur.album.id,
      artistId: nextArtist.id,
      artistName: nextArtist.name,
      title: update.title,
      releaseYear: update.clearReleaseYear ? null : update.releaseYear,
      coverPath: update.clearCover ? null : cur.album.coverPath,
      sourceType: cur.album.sourceType,
      burnedFromName: cur.album.burnedFromName,
      burnedAt: cur.album.burnedAt,
      contentFingerprint: cur.album.contentFingerprint,
      totalBytes: cur.album.totalBytes,
      isSample: cur.album.isSample,
      createdAt: cur.album.createdAt,
      trackCount: cur.album.trackCount,
    );
    final next = AlbumDetail(album: nextAlbum, artist: nextArtist, tracks: cur.tracks);
    _albums[idx] = next;
    _ctrl.add(null);
    return next;
  }

  @override
  Future<AlbumDetail> updateTrackMetadata(TrackMetadataUpdate update) async {
    for (var i = 0; i < _albums.length; i++) {
      final d = _albums[i];
      final tIdx = d.tracks.indexWhere((t) => t.id == update.trackId);
      if (tIdx >= 0) {
        final updatedTracks = List<Track>.from(d.tracks);
        final old = updatedTracks[tIdx];
        updatedTracks[tIdx] = Track(
          id: old.id,
          albumId: old.albumId,
          discNumber: update.discNumber,
          trackNumber: update.trackNumber,
          title: update.title,
          durationMs: old.durationMs,
          filePath: update.newFileName ?? old.filePath,
          mimeType: old.mimeType,
          fileSizeBytes: old.fileSizeBytes,
          sha256: old.sha256,
        );
        final next = AlbumDetail(
          album: d.album,
          artist: d.artist,
          tracks: updatedTracks,
        );
        _albums[i] = next;
        _ctrl.add(null);
        return next;
      }
    }
    throw StateError('Track not found');
  }

  @override
  Future<AlbumDetail> reorderAlbumTracks(
    String albumId,
    List<String> orderedTrackIds,
  ) async {
    final d = await getAlbum(albumId);
    if (d == null) throw StateError('Album not found');
    return d;
  }

  @override
  Future<void> deleteTrack(String trackId) async {}

  @override
  Future<List<AlbumDetail>> listAllAlbumDetails() async =>
      List<AlbumDetail>.unmodifiable(_albums);

  @override
  Stream<int> watchAlbumCount() async* {
    yield _albums.length;
    await for (final _ in _ctrl.stream) {
      yield _albums.length;
    }
  }

  @override
  Stream<bool> watchHasSampleAlbums() async* {
    yield _albums.any((d) => d.album.isSample);
    await for (final _ in _ctrl.stream) {
      yield _albums.any((d) => d.album.isSample);
    }
  }

  void dispose() => unawaited(_ctrl.close());
}

/// Fast in-memory [TransferSessionRepository] for widget tests.
class InMemoryTransferSessionRepository implements TransferSessionRepository {
  final Map<String, TransferSessionRecord> _records = {};
  final _ctrl = StreamController<List<TransferSessionRecord>>.broadcast();

  void _emit() => _ctrl.add(_records.values.toList(growable: false));

  @override
  Future<void> upsert(TransferSessionRecord record) async {
    _records[record.sessionId] = record;
    _emit();
  }

  @override
  Future<TransferSessionRecord?> get(String sessionId) async =>
      _records[sessionId];

  @override
  Future<void> updateProgress(
    String sessionId, {
    required int resumeFileIndex,
    required int resumeByteOffset,
    required int bytesTransferred,
    String? state,
  }) async {
    final existing = _records[sessionId];
    if (existing == null) return;
    _records[sessionId] = existing.copyWith(
      resumeFileIndex: resumeFileIndex,
      resumeByteOffset: resumeByteOffset,
      bytesTransferred: bytesTransferred,
      state: state ?? existing.state,
      updatedAt: DateTime.now().toUtc(),
    );
    _emit();
  }

  @override
  Future<void> updateState(
    String sessionId,
    String state, {
    String? albumId,
    String? errorCode,
    String? errorMessage,
  }) async {
    final existing = _records[sessionId];
    if (existing == null) return;
    _records[sessionId] = existing.copyWith(
      state: state,
      albumId: albumId,
      errorCode: errorCode,
      errorMessage: errorMessage,
      updatedAt: DateTime.now().toUtc(),
    );
    _emit();
  }

  @override
  Future<List<TransferSessionRecord>> listResumable({DateTime? now}) async {
    final cutoff = now ?? DateTime.now().toUtc();
    return _records.values
        .where(
          (r) =>
              TransferSessionStates.resumable.contains(r.state) &&
              cutoff.isBefore(r.expiresAt),
        )
        .toList(growable: false);
  }

  @override
  Stream<List<TransferSessionRecord>> watchAll() async* {
    yield _records.values.toList(growable: false);
    yield* _ctrl.stream;
  }

  @override
  Future<void> delete(String sessionId) async {
    _records.remove(sessionId);
    _emit();
  }

  @override
  Future<List<String>> purgeExpired({DateTime? now}) async => const [];

  void dispose() => unawaited(_ctrl.close());
}

/// Builds the 4 canonical BurnDrop sample albums synchronously in memory for
/// sub-second widget tests (mirrors `docs/ARCHITECTURE.md` §8).
List<AlbumDetail> buildInMemorySampleAlbums({
  Directory? libraryRoot,
}) {
  final created = DateTime.utc(2026, 2, 14, 21, 15);
  AlbumDetail make({
    required String id,
    required String artistName,
    required String albumTitle,
    required int year,
    required List<String> trackTitles,
    String? burnedFromName,
  }) {
    final artist = Artist(
      id: 'art-$id',
      name: artistName,
      sortKey: computeArtistSortKey(artistName, ignoreLeadingThe: true),
      createdAt: created,
      albumCount: 1,
    );
    final tracks = [
      for (var i = 0; i < trackTitles.length; i++)
        Track(
          id: '$id-t-$i',
          albumId: 'alb-$id',
          discNumber: 1,
          trackNumber: i + 1,
          title: trackTitles[i],
          durationMs: 12000,
          filePath: 'alb-$id/tracks/01_0${i + 1}_track.wav',
          mimeType: 'audio/wav',
          fileSizeBytes: 64,
          sha256: '$id$i'.padRight(64, 'a'),
        ),
    ];
    if (libraryRoot != null) {
      final trackDir = Directory('${libraryRoot.path}/alb-$id/tracks')
        ..createSync(recursive: true);
      for (var i = 0; i < tracks.length; i++) {
        File('${trackDir.path}/01_0${i + 1}_track.wav')
            .writeAsBytesSync(List<int>.filled(64, i + 1));
      }
    }
    final fp = computeContentFingerprint(
      tracks.map((t) => (sha256: t.sha256, fileSizeBytes: t.fileSizeBytes)),
    );
    final album = Album(
      id: 'alb-$id',
      artistId: artist.id,
      artistName: artistName,
      title: albumTitle,
      releaseYear: year,
      sourceType: burnedFromName != null
          ? AlbumSourceType.burnedCd
          : AlbumSourceType.imported,
      burnedFromName: burnedFromName,
      burnedAt: burnedFromName != null ? created : null,
      contentFingerprint: fp,
      totalBytes: tracks.length * 64,
      isSample: true,
      createdAt: created,
      trackCount: tracks.length,
    );
    return AlbumDetail(album: album, artist: artist, tracks: tracks);
  }

  return [
    make(
      id: '1',
      artistName: 'Analog Drift',
      albumTitle: 'Cassette Horizons',
      year: 1998,
      trackTitles: const ['Tape Warmup', 'Oxide Sky', 'Side B Fade'],
    ),
    make(
      id: '2',
      artistName: 'Björkholm Trio',
      albumTitle: 'Nordic Static',
      year: 2004,
      trackTitles: const ['Fjord Pulse', 'Glass Harmonics', 'Aurora Loop'],
    ),
    make(
      id: '3',
      artistName: 'The Midnight Press',
      albumTitle: 'Late Night FM',
      year: 2019,
      burnedFromName: "Maya's Pixel",
      trackTitles: const ['Dead Air', 'Tower Lights', 'Sign-Off Static'],
    ),
    make(
      id: '4',
      artistName: 'Zero Signal',
      albumTitle: 'Subway Dubs',
      year: 2023,
      trackTitles: const ['Platform 4', 'Third Rail', 'Last Local'],
    ),
  ];
}
