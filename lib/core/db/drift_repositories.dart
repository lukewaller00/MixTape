import 'dart:io';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:drift/drift.dart';
import 'package:meta/meta.dart';
import 'package:uuid/uuid.dart';

import '../models/models.dart';
import '../storage/library_storage.dart';
import 'app_database.dart';

const _uuid = Uuid();

int _nowUtcMs() => DateTime.now().toUtc().millisecondsSinceEpoch;

DateTime _fromUtcMs(int ms) =>
    DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);

/// Drift-backed implementation of [SettingsRepository].
class DriftSettingsRepository implements SettingsRepository {
  DriftSettingsRepository(this._db);

  final AppDatabase _db;

  @override
  Future<AppSettings> load() async {
    final rows = await _db.select(_db.appSettingsTable).get();
    return _mapRows(rows);
  }

  @override
  Stream<AppSettings> watch() {
    return _db.select(_db.appSettingsTable).watch().map(_mapRows);
  }

  @override
  Future<void> setIgnoreLeadingThe(bool value) async {
    final now = _nowUtcMs();
    await _db.transaction(() async {
      await _upsertSetting(
        AppSettings.keyIgnoreLeadingThe,
        value ? 'true' : 'false',
        now,
      );
      final artists = await _db.select(_db.artists).get();
      for (final artist in artists) {
        final newKey = computeArtistSortKey(
          artist.name,
          ignoreLeadingThe: value,
        );
        if (newKey != artist.sortKey) {
          await (_db.update(_db.artists)
                ..where((t) => t.id.equals(artist.id)))
              .write(ArtistsCompanion(sortKey: Value(newKey)));
        }
      }
    });
  }

  @override
  Future<void> setDeviceDisplayName(String displayName) async {
    final sanitized = displayName.trim();
    final bounded = sanitized.isEmpty
        ? AppSettings.defaultDeviceDisplayName
        : (sanitized.length > 32 ? sanitized.substring(0, 32) : sanitized);
    await _upsertSetting(AppSettings.keyDeviceDisplayName, bounded, _nowUtcMs());
  }

  @override
  Future<void> setBurnSfxEnabled(bool value) async {
    await _upsertSetting(
      AppSettings.keyBurnSfxEnabled,
      value ? 'true' : 'false',
      _nowUtcMs(),
    );
  }

  Future<void> _upsertSetting(String key, String value, int nowMs) async {
    await _db.into(_db.appSettingsTable).insertOnConflictUpdate(
          AppSettingsTableCompanion.insert(
            key: key,
            value: value,
            updatedAt: nowMs,
          ),
        );
  }

  AppSettings _mapRows(List<AppSettingRow> rows) {
    final map = {for (final r in rows) r.key: r.value};
    final ignoreLeadingThe =
        (map[AppSettings.keyIgnoreLeadingThe] ?? 'true') != 'false';
    final displayName =
        map[AppSettings.keyDeviceDisplayName] ?? AppSettings.defaultDeviceDisplayName;
    final burnSfxEnabled =
        (map[AppSettings.keyBurnSfxEnabled] ?? 'true') != 'false';
    return AppSettings(
      ignoreLeadingThe: ignoreLeadingThe,
      deviceDisplayName: displayName,
      burnSfxEnabled: burnSfxEnabled,
    );
  }
}

/// Drift-backed implementation of [LibraryRepository] paired with [LibraryStorage].
class DriftLibraryRepository implements LibraryRepository {
  final AppDatabase _db;
  final LibraryStorage _storage;
  final SettingsRepository _settings;
  final Future<void> Function()? _beforeCommitHook;

  DriftLibraryRepository({
    required AppDatabase db,
    required LibraryStorage storage,
    required SettingsRepository settings,
    @visibleForTesting Future<void> Function()? beforeCommitHook,
  }) : this._internal(db, storage, settings, beforeCommitHook);

  DriftLibraryRepository._internal(
    this._db,
    this._storage,
    this._settings,
    this._beforeCommitHook,
  );

  @override
  Stream<List<ArtistShelfSection>> watchShelf() {
    // Watch artists, albums, and tracks tables via customSelect so any insert,
    // update, delete, or sort_key rebuild re-emits deterministically.
    final artistQuery = _db.customSelect(
      '''
      SELECT
        a.id,
        a.name,
        a.sort_key,
        a.created_at,
        COUNT(al.id) AS album_count
      FROM artists a
      INNER JOIN albums al ON al.artist_id = a.id
      GROUP BY a.id
      ORDER BY
        CASE WHEN a.sort_key GLOB '[a-z]*' THEN 0 ELSE 1 END ASC,
        a.sort_key ASC,
        LOWER(a.name) ASC,
        a.id ASC
      ''',
      readsFrom: {_db.artists, _db.albums, _db.tracks},
    );

    return artistQuery.watch().asyncMap((artistRows) async {
      if (artistRows.isEmpty) return const <ArtistShelfSection>[];

      final albumRows = await _db.customSelect(
        '''
        SELECT
          al.id,
          al.artist_id,
          a.name AS artist_name,
          al.title,
          al.release_year,
          al.cover_path,
          al.source_type,
          al.burned_from_name,
          al.burned_at,
          al.content_fingerprint,
          al.total_bytes,
          al.is_sample,
          al.created_at,
          COUNT(t.id) AS track_count
        FROM albums al
        INNER JOIN artists a ON a.id = al.artist_id
        LEFT JOIN tracks t ON t.album_id = al.id
        GROUP BY al.id
        ORDER BY
          COALESCE(al.release_year, 9999) ASC,
          LOWER(al.title) ASC,
          al.created_at ASC
        ''',
        readsFrom: {_db.albums, _db.artists, _db.tracks},
      ).get();

      final albumsByArtist = <String, List<Album>>{};
      for (final row in albumRows) {
        final album = _mapAlbumRow(row);
        albumsByArtist.putIfAbsent(album.artistId, () => <Album>[]).add(album);
      }

      final sections = <ArtistShelfSection>[];
      for (final row in artistRows) {
        final artist = Artist(
          id: row.read<String>('id'),
          name: row.read<String>('name'),
          sortKey: row.read<String>('sort_key'),
          createdAt: _fromUtcMs(row.read<int>('created_at')),
          albumCount: row.read<int>('album_count'),
        );
        final albums = albumsByArtist[artist.id] ?? const <Album>[];
        if (albums.isNotEmpty) {
          sections.add(ArtistShelfSection(artist: artist, albums: albums));
        }
      }
      return sections;
    });
  }

  @override
  Stream<AlbumDetail?> watchAlbum(String albumId) {
    final query = _db.customSelect(
      '''
      SELECT
        al.id,
        al.artist_id,
        a.name AS artist_name,
        a.sort_key AS artist_sort_key,
        a.created_at AS artist_created_at,
        al.title,
        al.release_year,
        al.cover_path,
        al.source_type,
        al.burned_from_name,
        al.burned_at,
        al.content_fingerprint,
        al.total_bytes,
        al.is_sample,
        al.created_at,
        (SELECT COUNT(*) FROM albums al2 WHERE al2.artist_id = a.id) AS artist_album_count,
        (SELECT COUNT(*) FROM tracks t2 WHERE t2.album_id = al.id) AS track_count
      FROM albums al
      INNER JOIN artists a ON a.id = al.artist_id
      WHERE al.id = ?
      ''',
      variables: [Variable.withString(albumId)],
      readsFrom: {_db.albums, _db.artists, _db.tracks},
    );

    return query.watchSingleOrNull().asyncMap((row) async {
      if (row == null) return null;
      return _buildAlbumDetail(row);
    });
  }

  @override
  Future<AlbumDetail?> getAlbum(String albumId) async {
    final row = await _db.customSelect(
      '''
      SELECT
        al.id,
        al.artist_id,
        a.name AS artist_name,
        a.sort_key AS artist_sort_key,
        a.created_at AS artist_created_at,
        al.title,
        al.release_year,
        al.cover_path,
        al.source_type,
        al.burned_from_name,
        al.burned_at,
        al.content_fingerprint,
        al.total_bytes,
        al.is_sample,
        al.created_at,
        (SELECT COUNT(*) FROM albums al2 WHERE al2.artist_id = a.id) AS artist_album_count,
        (SELECT COUNT(*) FROM tracks t2 WHERE t2.album_id = al.id) AS track_count
      FROM albums al
      INNER JOIN artists a ON a.id = al.artist_id
      WHERE al.id = ?
      ''',
      variables: [Variable.withString(albumId)],
    ).getSingleOrNull();
    if (row == null) return null;
    return _buildAlbumDetail(row);
  }

  @override
  Future<List<Album>> findByFingerprint(String fingerprint) async {
    final rows = await _db.customSelect(
      '''
      SELECT
        al.id,
        al.artist_id,
        a.name AS artist_name,
        al.title,
        al.release_year,
        al.cover_path,
        al.source_type,
        al.burned_from_name,
        al.burned_at,
        al.content_fingerprint,
        al.total_bytes,
        al.is_sample,
        al.created_at,
        COUNT(t.id) AS track_count
      FROM albums al
      INNER JOIN artists a ON a.id = al.artist_id
      LEFT JOIN tracks t ON t.album_id = al.id
      WHERE al.content_fingerprint = ?
      GROUP BY al.id
      ORDER BY al.created_at ASC
      ''',
      variables: [Variable.withString(fingerprint)],
    ).get();
    return rows.map(_mapAlbumRow).toList();
  }

  @override
  Future<List<Album>> findLikelyDuplicates({
    required String artistName,
    required String albumTitle,
    required int trackCount,
    required int totalBytes,
  }) async {
    final targetKey = computeQuickAlbumPrecheckKey(
      artistName: artistName,
      albumTitle: albumTitle,
      trackCount: trackCount,
      totalBytes: totalBytes,
    );

    final rows = await _db.customSelect(
      '''
      SELECT
        al.id,
        al.artist_id,
        a.name AS artist_name,
        al.title,
        al.release_year,
        al.cover_path,
        al.source_type,
        al.burned_from_name,
        al.burned_at,
        al.content_fingerprint,
        al.total_bytes,
        al.is_sample,
        al.created_at,
        COUNT(t.id) AS track_count
      FROM albums al
      INNER JOIN artists a ON a.id = al.artist_id
      LEFT JOIN tracks t ON t.album_id = al.id
      WHERE al.total_bytes = ?
      GROUP BY al.id
      HAVING COUNT(t.id) = ?
      ''',
      variables: [
        Variable.withInt(totalBytes),
        Variable.withInt(trackCount),
      ],
    ).get();

    return rows.map(_mapAlbumRow).where((album) {
      final candidateKey = computeQuickAlbumPrecheckKey(
        artistName: album.artistName,
        albumTitle: album.title,
        trackCount: album.trackCount,
        totalBytes: album.totalBytes,
      );
      return candidateKey == targetKey;
    }).toList();
  }

  @override
  Future<Album> commitStagedAlbum(StagedAlbumCommit commit) async {
    final newAlbumId = _uuid.v4();
    final nowMs = _nowUtcMs();
    final settings = await _settings.load();

    // Recompute artist display/canonical/sort_key strictly locally (never trust sender's sort_key).
    final displayArtistName = commit.artistName.trim().isEmpty
        ? kUnknownArtistName
        : commit.artistName.trim().replaceAll(RegExp(r'\s+'), ' ');
    final canonicalName = computeArtistCanonicalName(displayArtistName);
    final sortKey = computeArtistSortKey(
      displayArtistName,
      ignoreLeadingThe: settings.ignoreLeadingThe,
    );
    final displayAlbumTitle = commit.albumTitle.trim().isEmpty
        ? 'Untitled Album'
        : commit.albumTitle.trim();
    final fingerprint = commit.contentFingerprint;

    // Step 1 & 2: Verify staged files + promote `library/<newAlbumId>.tmp` → `library/<newAlbumId>`.
    final prepared = await _storage.prepareAndPromoteAlbum(
      commit: commit,
      albumId: newAlbumId,
    );

    final replacedAlbumIds = <String>[];
    late Album committedAlbum;

    try {
      // Step 3: Single Drift transaction for artist + album + tracks (+ optional replace/session update).
      await _db.transaction(() async {
        // Upsert artist by canonical_name UNIQUE key.
        final existingArtist = await (_db.select(_db.artists)
              ..where((t) => t.canonicalName.equals(canonicalName)))
            .getSingleOrNull();

        final String artistId;
        final String resolvedArtistName;
        if (existingArtist != null) {
          artistId = existingArtist.id;
          resolvedArtistName = existingArtist.name;
        } else {
          artistId = _uuid.v4();
          resolvedArtistName = displayArtistName;
          await _db.into(_db.artists).insert(
                ArtistsCompanion.insert(
                  id: artistId,
                  name: resolvedArtistName,
                  canonicalName: canonicalName,
                  sortKey: sortKey,
                  createdAt: nowMs,
                ),
              );
        }

        final sourceType = commit.isBurnedCd
            ? AlbumSourceType.burnedCd
            : (commit.isCustom
                ? AlbumSourceType.custom
                : AlbumSourceType.imported);
        final burnedAtMs = commit.isBurnedCd
            ? (commit.burnedAt?.toUtc().millisecondsSinceEpoch ?? nowMs)
            : null;

        await _db.into(_db.albums).insert(
              AlbumsCompanion.insert(
                id: newAlbumId,
                artistId: artistId,
                title: displayAlbumTitle,
                releaseYear: Value(commit.releaseYear),
                coverPath: Value(prepared.coverRelativePath),
                sourceType: sourceType.dbValue,
                burnedFromName: Value(commit.burnedFromName),
                burnedAt: Value(burnedAtMs),
                contentFingerprint: fingerprint,
                totalBytes: Value(commit.totalBytes),
                isSample: Value(commit.isSample),
                createdAt: nowMs,
              ),
            );

        await _db.batch((batch) {
          for (var i = 0; i < commit.tracks.length; i++) {
            final t = commit.tracks[i];
            batch.insert(
              _db.tracks,
              TracksCompanion.insert(
                id: _uuid.v4(),
                albumId: newAlbumId,
                discNumber: Value(t.discNumber),
                trackNumber: Value(t.trackNumber),
                title: t.title.trim().isEmpty ? 'Track ${i + 1}' : t.title.trim(),
                durationMs: Value(t.durationMs),
                filePath: prepared.trackRelativePaths[i],
                mimeType: t.mimeType,
                fileSizeBytes: t.fileSizeBytes,
                sha256: t.sha256.toLowerCase(),
              ),
            );
          }
        });

        // Handle DuplicatePolicy.replace inside the same DB transaction.
        if (commit.duplicatePolicy == DuplicatePolicy.replace) {
          String? targetOldId = commit.replaceAlbumId;
          if (targetOldId == null) {
            final dup = await (_db.select(_db.albums)
                  ..where(
                    (a) =>
                        a.contentFingerprint.equals(fingerprint) &
                        a.id.isNotValue(newAlbumId),
                  )
                  ..limit(1))
                .getSingleOrNull();
            targetOldId = dup?.id;
          }
          if (targetOldId != null && targetOldId != newAlbumId) {
            final oldAlbum = await (_db.select(_db.albums)
                  ..where((a) => a.id.equals(targetOldId!)))
                .getSingleOrNull();
            if (oldAlbum != null) {
              await (_db.delete(_db.albums)
                    ..where((a) => a.id.equals(oldAlbum.id)))
                  .go();
              replacedAlbumIds.add(oldAlbum.id);
              await _deleteArtistIfOrphaned(oldAlbum.artistId);
            }
          }
        }

        // Mark associated transfer session completed inside the same transaction.
        if (commit.transferSessionId != null) {
          await (_db.update(_db.transferSessions)
                ..where((s) => s.sessionId.equals(commit.transferSessionId!)))
              .write(
            TransferSessionsCompanion(
              albumId: Value(newAlbumId),
              state: const Value(TransferSessionStates.completed),
              bytesTransferred: Value(commit.totalBytes),
              updatedAt: Value(nowMs),
            ),
          );
        }

        if (_beforeCommitHook != null) {
          await _beforeCommitHook();
        }

        committedAlbum = Album(
          id: newAlbumId,
          artistId: artistId,
          artistName: resolvedArtistName,
          title: displayAlbumTitle,
          releaseYear: commit.releaseYear,
          coverPath: prepared.coverRelativePath,
          sourceType: sourceType,
          burnedFromName: commit.burnedFromName,
          burnedAt: burnedAtMs != null ? _fromUtcMs(burnedAtMs) : null,
          contentFingerprint: fingerprint,
          totalBytes: commit.totalBytes,
          isSample: commit.isSample,
          createdAt: _fromUtcMs(nowMs),
          trackCount: commit.tracks.length,
        );
      });
    } catch (_) {
      // Step 3 rollback: delete promoted library directory on any DB error.
      await _storage.rollbackCommittedAlbum(newAlbumId);
      rethrow;
    }

    // Step 4: Clean up staging dir and any replaced old album directories after DB commit.
    try {
      await _storage.deleteStagingPath(commit.stagingDirPath);
    } catch (_) {}
    for (final oldId in replacedAlbumIds) {
      try {
        await _storage.deleteAlbumDirectory(oldId);
      } catch (_) {}
    }

    return committedAlbum;
  }

  @override
  Future<void> deleteAlbum(String albumId) async {
    await _db.transaction(() async {
      final album = await (_db.select(_db.albums)
            ..where((a) => a.id.equals(albumId)))
          .getSingleOrNull();
      if (album == null) return;

      await (_db.delete(_db.albums)..where((a) => a.id.equals(albumId))).go();
      await _deleteArtistIfOrphaned(album.artistId);
    });

    await _storage.deleteAlbumDirectory(albumId);
  }

  @override
  Future<int> deleteSampleAlbums() async {
    final removedIds = <String>[];
    await _db.transaction(() async {
      final sampleAlbums = await (_db.select(_db.albums)
            ..where((a) => a.isSample.equals(true)))
          .get();
      if (sampleAlbums.isEmpty) return;

      final affectedArtists = <String>{};
      for (final album in sampleAlbums) {
        removedIds.add(album.id);
        affectedArtists.add(album.artistId);
      }

      await (_db.delete(_db.albums)..where((a) => a.isSample.equals(true)))
          .go();

      for (final artistId in affectedArtists) {
        await _deleteArtistIfOrphaned(artistId);
      }
    });

    for (final id in removedIds) {
      try {
        await _storage.deleteAlbumDirectory(id);
      } catch (_) {}
    }
    return removedIds.length;
  }

  @override
  Future<void> rebuildSortKeys({required bool ignoreLeadingThe}) async {
    await _settings.setIgnoreLeadingThe(ignoreLeadingThe);
  }

  @override
  Future<AlbumDetail> updateAlbumMetadata(AlbumMetadataUpdate update) async {
    final existing = await getAlbum(update.albumId);
    if (existing == null) {
      throw StateError('Album not found: ${update.albumId}');
    }

    final trimmedTitle = update.title.trim();
    if (trimmedTitle.isEmpty) {
      throw ArgumentError.value(update.title, 'title', 'must not be empty');
    }
    final displayArtistName = update.artistName.trim().isEmpty
        ? kUnknownArtistName
        : update.artistName.trim().replaceAll(RegExp(r'\s+'), ' ');

    final settings = await _settings.load();
    final canonicalName = computeArtistCanonicalName(displayArtistName);
    final sortKey = computeArtistSortKey(
      displayArtistName,
      ignoreLeadingThe: settings.ignoreLeadingThe,
    );
    final nowMs = _nowUtcMs();
    final nextYear = update.clearReleaseYear ? null : update.releaseYear;

    // Handle cover replacement/clear on disk first so DB keeps consistent path.
    var nextCoverPath = existing.album.coverPath;
    if (update.clearCover) {
      await _storage.clearAlbumCover(existing.album.id, existing.album.coverPath);
      nextCoverPath = null;
    } else if (update.newCoverSourcePath != null &&
        update.newCoverSourcePath!.trim().isNotEmpty) {
      nextCoverPath = await _storage.replaceAlbumCover(
        existing.album.id,
        File(update.newCoverSourcePath!),
      );
    }

    // Best-effort sync of album tags into audio files on disk + re-hash.
    final updatedTracks = <({String id, int fileSizeBytes, String sha256})>[];
    for (final track in existing.tracks) {
      final trackFile = _storage.resolveLibraryFile(track.filePath);
      if (await trackFile.exists()) {
        _bestEffortWriteTrackTags(
          trackFile,
          title: track.title,
          artist: displayArtistName,
          album: trimmedTitle,
          year: nextYear,
          trackNumber: track.trackNumber,
          discNumber: track.discNumber,
        );
        final stats = await LibraryStorage.measureAndHashFile(trackFile);
        updatedTracks.add((
          id: track.id,
          fileSizeBytes: stats.fileSizeBytes,
          sha256: stats.sha256,
        ));
      } else {
        updatedTracks.add((
          id: track.id,
          fileSizeBytes: track.fileSizeBytes,
          sha256: track.sha256,
        ));
      }
    }

    final newTotalBytes =
        updatedTracks.fold<int>(0, (sum, t) => sum + t.fileSizeBytes);
    final newFingerprint = computeContentFingerprint(
      updatedTracks.map((t) => (sha256: t.sha256, fileSizeBytes: t.fileSizeBytes)),
    );

    await _db.transaction(() async {
      final existingArtist = await (_db.select(_db.artists)
            ..where((t) => t.canonicalName.equals(canonicalName)))
          .getSingleOrNull();

      final String targetArtistId;
      if (existingArtist != null) {
        targetArtistId = existingArtist.id;
        // Preserve user's exact casing update if renaming within same canonical artist.
        if (existingArtist.name != displayArtistName ||
            existingArtist.sortKey != sortKey) {
          await (_db.update(_db.artists)
                ..where((t) => t.id.equals(targetArtistId)))
              .write(
            ArtistsCompanion(
              name: Value(displayArtistName),
              sortKey: Value(sortKey),
            ),
          );
        }
      } else {
        targetArtistId = _uuid.v4();
        await _db.into(_db.artists).insert(
              ArtistsCompanion.insert(
                id: targetArtistId,
                name: displayArtistName,
                canonicalName: canonicalName,
                sortKey: sortKey,
                createdAt: nowMs,
              ),
            );
      }

      await (_db.update(_db.albums)..where((a) => a.id.equals(update.albumId)))
          .write(
        AlbumsCompanion(
          artistId: Value(targetArtistId),
          title: Value(trimmedTitle),
          releaseYear: Value(nextYear),
          coverPath: Value(nextCoverPath),
          contentFingerprint: Value(newFingerprint),
          totalBytes: Value(newTotalBytes),
        ),
      );

      for (final ut in updatedTracks) {
        await (_db.update(_db.tracks)..where((t) => t.id.equals(ut.id))).write(
          TracksCompanion(
            fileSizeBytes: Value(ut.fileSizeBytes),
            sha256: Value(ut.sha256),
          ),
        );
      }

      if (existing.album.artistId != targetArtistId) {
        await _deleteArtistIfOrphaned(existing.album.artistId);
      }
    });

    return (await getAlbum(update.albumId))!;
  }

  @override
  Future<AlbumDetail> updateTrackMetadata(TrackMetadataUpdate update) async {
    final trackRow = await (_db.select(_db.tracks)
          ..where((t) => t.id.equals(update.trackId)))
        .getSingleOrNull();
    if (trackRow == null) {
      throw StateError('Track not found: ${update.trackId}');
    }
    final detail = await getAlbum(trackRow.albumId);
    if (detail == null) {
      throw StateError('Parent album not found: ${trackRow.albumId}');
    }

    final trimmedTitle = update.title.trim();
    if (trimmedTitle.isEmpty) {
      throw ArgumentError.value(update.title, 'title', 'must not be empty');
    }
    final discNo = update.discNumber < 1 ? 1 : update.discNumber;
    final trackNo = update.trackNumber < 1 ? 1 : update.trackNumber;

    var nextRelativePath = trackRow.filePath;
    var nextSize = trackRow.fileSizeBytes;
    var nextSha = trackRow.sha256;

    if (update.newFileName != null && update.newFileName!.trim().isNotEmpty) {
      final renamed = await _storage.renameTrackFile(
        albumId: detail.album.id,
        currentRelativePath: trackRow.filePath,
        requestedFileName: update.newFileName!,
      );
      nextRelativePath = renamed.relativePath;
      nextSize = renamed.fileSizeBytes;
      nextSha = renamed.sha256;
    }

    final trackFile = _storage.resolveLibraryFile(nextRelativePath);
    if (await trackFile.exists()) {
      _bestEffortWriteTrackTags(
        trackFile,
        title: trimmedTitle,
        artist: detail.artist.name,
        album: detail.album.title,
        year: detail.album.releaseYear,
        trackNumber: trackNo,
        discNumber: discNo,
      );
      final stats = await LibraryStorage.measureAndHashFile(trackFile);
      nextSize = stats.fileSizeBytes;
      nextSha = stats.sha256;
    }

    await _db.transaction(() async {
      await (_db.update(_db.tracks)..where((t) => t.id.equals(update.trackId)))
          .write(
        TracksCompanion(
          title: Value(trimmedTitle),
          discNumber: Value(discNo),
          trackNumber: Value(trackNo),
          filePath: Value(nextRelativePath),
          fileSizeBytes: Value(nextSize),
          sha256: Value(nextSha),
        ),
      );
      await _recomputeAlbumStatsInTxn(detail.album.id);
    });

    return (await getAlbum(detail.album.id))!;
  }

  @override
  Future<AlbumDetail> reorderAlbumTracks(
    String albumId,
    List<String> orderedTrackIds,
  ) async {
    final detail = await getAlbum(albumId);
    if (detail == null) {
      throw StateError('Album not found: $albumId');
    }
    await _db.transaction(() async {
      var pos = 1;
      for (final trackId in orderedTrackIds) {
        await (_db.update(_db.tracks)
              ..where((t) => t.id.equals(trackId) & t.albumId.equals(albumId)))
            .write(TracksCompanion(trackNumber: Value(pos++)));
      }
      await _recomputeAlbumStatsInTxn(albumId);
    });
    return (await getAlbum(albumId))!;
  }

  @override
  Future<void> deleteTrack(String trackId) async {
    final trackRow = await (_db.select(_db.tracks)
          ..where((t) => t.id.equals(trackId)))
        .getSingleOrNull();
    if (trackRow == null) return;

    final siblingCountExp = _db.tracks.id.count();
    final countRow = await (_db.selectOnly(_db.tracks)
          ..addColumns([siblingCountExp])
          ..where(_db.tracks.albumId.equals(trackRow.albumId)))
        .getSingle();
    final totalTracks = countRow.read(siblingCountExp) ?? 0;

    if (totalTracks <= 1) {
      await deleteAlbum(trackRow.albumId);
      return;
    }

    await _db.transaction(() async {
      await (_db.delete(_db.tracks)..where((t) => t.id.equals(trackId))).go();
      await _recomputeAlbumStatsInTxn(trackRow.albumId);
    });
    await _storage.deleteLibraryFile(trackRow.filePath);
    await _storage.deleteTrackLyricsFile(trackRow.albumId, trackId);
  }

  @override
  Future<List<AlbumDetail>> listAllAlbumDetails() async {
    final rows = await _db.customSelect(
      '''
      SELECT
        al.id,
        al.artist_id,
        a.name AS artist_name,
        a.sort_key AS artist_sort_key,
        a.created_at AS artist_created_at,
        al.title,
        al.release_year,
        al.cover_path,
        al.source_type,
        al.burned_from_name,
        al.burned_at,
        al.content_fingerprint,
        al.total_bytes,
        al.is_sample,
        al.created_at,
        (SELECT COUNT(*) FROM albums al2 WHERE al2.artist_id = a.id) AS artist_album_count,
        (SELECT COUNT(*) FROM tracks t2 WHERE t2.album_id = al.id) AS track_count
      FROM albums al
      INNER JOIN artists a ON a.id = al.artist_id
      ORDER BY
        CASE WHEN a.sort_key GLOB '[a-z]*' THEN 0 ELSE 1 END ASC,
        a.sort_key ASC,
        LOWER(a.name) ASC,
        COALESCE(al.release_year, 9999) ASC,
        LOWER(al.title) ASC
      ''',
    ).get();
    final details = <AlbumDetail>[];
    for (final row in rows) {
      details.add(await _buildAlbumDetail(row));
    }
    return details;
  }

  Future<void> _recomputeAlbumStatsInTxn(String albumId) async {
    final tracks = await (_db.select(_db.tracks)
          ..where((t) => t.albumId.equals(albumId)))
        .get();
    final totalBytes = tracks.fold<int>(0, (sum, t) => sum + t.fileSizeBytes);
    final fp = computeContentFingerprint(
      tracks.map((t) => (sha256: t.sha256, fileSizeBytes: t.fileSizeBytes)),
    );
    await (_db.update(_db.albums)..where((a) => a.id.equals(albumId))).write(
      AlbumsCompanion(
        totalBytes: Value(totalBytes),
        contentFingerprint: Value(fp),
      ),
    );
  }

  static void _bestEffortWriteTrackTags(
    File trackFile, {
    required String title,
    required String artist,
    required String album,
    int? year,
    int? trackNumber,
    int? discNumber,
  }) {
    try {
      updateMetadata(trackFile, (metadata) {
        metadata.setTitle(title);
        metadata.setArtist(artist);
        metadata.setAlbum(album);
        if (year != null && year > 0) {
          metadata.setYear(DateTime(year));
        }
        if (trackNumber != null && trackNumber > 0) {
          metadata.setTrackNumber(trackNumber);
        }
        if (discNumber != null && discNumber > 0) {
          metadata.setCD(discNumber, null);
        }
      });
    } catch (_) {
      // WAV or tag-less containers may throw; DB & filename updates remain valid.
    }
  }

  @override
  Stream<int> watchAlbumCount() {
    final countExp = _db.albums.id.count();
    final query = _db.selectOnly(_db.albums)..addColumns([countExp]);
    return query.watchSingle().map((row) => row.read(countExp) ?? 0);
  }

  @override
  Stream<bool> watchHasSampleAlbums() {
    final countExp = _db.albums.id.count();
    final query = _db.selectOnly(_db.albums)
      ..addColumns([countExp])
      ..where(_db.albums.isSample.equals(true));
    return query.watchSingle().map((row) => (row.read(countExp) ?? 0) > 0);
  }

  /// Returns all committed album IDs for startup orphan GC.
  Future<Set<String>> listCommittedAlbumIds() async {
    final rows = await (_db.selectOnly(_db.albums)
          ..addColumns([_db.albums.id]))
        .get();
    return rows.map((r) => r.read(_db.albums.id)!).toSet();
  }

  Future<void> _deleteArtistIfOrphaned(String artistId) async {
    final countExp = _db.albums.id.count();
    final row = await (_db.selectOnly(_db.albums)
          ..addColumns([countExp])
          ..where(_db.albums.artistId.equals(artistId)))
        .getSingle();
    final remaining = row.read(countExp) ?? 0;
    if (remaining == 0) {
      await (_db.delete(_db.artists)..where((a) => a.id.equals(artistId))).go();
    }
  }

  Future<AlbumDetail> _buildAlbumDetail(QueryRow row) async {
    final album = _mapAlbumRow(row);
    final artist = Artist(
      id: album.artistId,
      name: album.artistName,
      sortKey: row.read<String>('artist_sort_key'),
      createdAt: _fromUtcMs(row.read<int>('artist_created_at')),
      albumCount: row.read<int>('artist_album_count'),
    );

    final trackRows = await _db.customSelect(
      '''
      SELECT
        id,
        album_id,
        disc_number,
        track_number,
        title,
        duration_ms,
        file_path,
        mime_type,
        file_size_bytes,
        sha256
      FROM tracks
      WHERE album_id = ?
      ORDER BY disc_number ASC, track_number ASC, LOWER(title) ASC
      ''',
      variables: [Variable.withString(album.id)],
    ).get();

    final tracks = trackRows
        .map(
          (t) => Track(
            id: t.read<String>('id'),
            albumId: t.read<String>('album_id'),
            discNumber: t.read<int>('disc_number'),
            trackNumber: t.read<int>('track_number'),
            title: t.read<String>('title'),
            durationMs: t.read<int>('duration_ms'),
            filePath: t.read<String>('file_path'),
            mimeType: t.read<String>('mime_type'),
            fileSizeBytes: t.read<int>('file_size_bytes'),
            sha256: t.read<String>('sha256'),
          ),
        )
        .toList();

    return AlbumDetail(album: album, artist: artist, tracks: tracks);
  }

  Album _mapAlbumRow(QueryRow row) {
    final burnedAtMs = row.readNullable<int>('burned_at');
    return Album(
      id: row.read<String>('id'),
      artistId: row.read<String>('artist_id'),
      artistName: row.read<String>('artist_name'),
      title: row.read<String>('title'),
      releaseYear: row.readNullable<int>('release_year'),
      coverPath: row.readNullable<String>('cover_path'),
      sourceType: AlbumSourceType.fromDb(row.read<String>('source_type')),
      burnedFromName: row.readNullable<String>('burned_from_name'),
      burnedAt: burnedAtMs != null ? _fromUtcMs(burnedAtMs) : null,
      contentFingerprint: row.read<String>('content_fingerprint'),
      totalBytes: row.read<int>('total_bytes'),
      isSample: row.read<int>('is_sample') == 1,
      createdAt: _fromUtcMs(row.read<int>('created_at')),
      trackCount: row.read<int>('track_count'),
    );
  }
}

/// Drift-backed implementation of [TransferSessionRepository].
class DriftTransferSessionRepository implements TransferSessionRepository {
  DriftTransferSessionRepository(this._db);

  final AppDatabase _db;

  @override
  Future<void> upsert(TransferSessionRecord record) async {
    await _db.into(_db.transferSessions).insertOnConflictUpdate(
          TransferSessionsCompanion.insert(
            sessionId: record.sessionId,
            direction: record.direction.dbValue,
            peerName: Value(record.peerName),
            peerOs: Value(record.peerOs),
            albumId: Value(record.albumId),
            albumTitle: record.albumTitle,
            contentFingerprint: Value(record.contentFingerprint),
            state: record.state,
            resumeFileIndex: Value(record.resumeFileIndex),
            resumeByteOffset: Value(record.resumeByteOffset),
            totalBytes: Value(record.totalBytes),
            bytesTransferred: Value(record.bytesTransferred),
            stagingDir: Value(record.stagingDir),
            manifestJson: Value(record.manifestJson),
            errorCode: Value(record.errorCode),
            errorMessage: Value(record.errorMessage),
            createdAt: record.createdAt.toUtc().millisecondsSinceEpoch,
            updatedAt: record.updatedAt.toUtc().millisecondsSinceEpoch,
            expiresAt: record.expiresAt.toUtc().millisecondsSinceEpoch,
          ),
        );
  }

  @override
  Future<TransferSessionRecord?> get(String sessionId) async {
    final row = await (_db.select(_db.transferSessions)
          ..where((s) => s.sessionId.equals(sessionId)))
        .getSingleOrNull();
    return row == null ? null : _map(row);
  }

  @override
  Future<void> updateProgress(
    String sessionId, {
    required int resumeFileIndex,
    required int resumeByteOffset,
    required int bytesTransferred,
    String? state,
  }) async {
    await (_db.update(_db.transferSessions)
          ..where((s) => s.sessionId.equals(sessionId)))
        .write(
      TransferSessionsCompanion(
        resumeFileIndex: Value(resumeFileIndex),
        resumeByteOffset: Value(resumeByteOffset),
        bytesTransferred: Value(bytesTransferred),
        state: state != null ? Value(state) : const Value.absent(),
        updatedAt: Value(_nowUtcMs()),
      ),
    );
  }

  @override
  Future<void> updateState(
    String sessionId,
    String state, {
    String? albumId,
    String? errorCode,
    String? errorMessage,
  }) async {
    await (_db.update(_db.transferSessions)
          ..where((s) => s.sessionId.equals(sessionId)))
        .write(
      TransferSessionsCompanion(
        state: Value(state),
        albumId: albumId != null ? Value(albumId) : const Value.absent(),
        errorCode: errorCode != null ? Value(errorCode) : const Value.absent(),
        errorMessage:
            errorMessage != null ? Value(errorMessage) : const Value.absent(),
        updatedAt: Value(_nowUtcMs()),
      ),
    );
  }

  @override
  Future<List<TransferSessionRecord>> listResumable({DateTime? now}) async {
    final nowMs = (now ?? DateTime.now()).toUtc().millisecondsSinceEpoch;
    final rows = await (_db.select(_db.transferSessions)
          ..where(
            (s) =>
                s.state.isIn(TransferSessionStates.resumable) &
                s.expiresAt.isBiggerThanValue(nowMs),
          )
          ..orderBy([(s) => OrderingTerm.desc(s.updatedAt)]))
        .get();
    return rows.map(_map).toList();
  }

  @override
  Stream<List<TransferSessionRecord>> watchAll() {
    return (_db.select(_db.transferSessions)
          ..orderBy([(s) => OrderingTerm.desc(s.updatedAt)]))
        .watch()
        .map((rows) => rows.map(_map).toList());
  }

  @override
  Future<void> delete(String sessionId) async {
    await (_db.delete(_db.transferSessions)
          ..where((s) => s.sessionId.equals(sessionId)))
        .go();
  }

  @override
  Future<List<String>> purgeExpired({DateTime? now}) async {
    final nowMs = (now ?? DateTime.now()).toUtc().millisecondsSinceEpoch;
    final expired = await (_db.select(_db.transferSessions)
          ..where(
            (s) =>
                s.expiresAt.isSmallerOrEqualValue(nowMs) &
                s.state.isNotValue(TransferSessionStates.completed),
          ))
        .get();
    final ids = expired.map((r) => r.sessionId).toList();
    if (ids.isNotEmpty) {
      await (_db.delete(_db.transferSessions)
            ..where((s) => s.sessionId.isIn(ids)))
          .go();
    }
    return ids;
  }

  TransferSessionRecord _map(TransferSessionRow row) => TransferSessionRecord(
        sessionId: row.sessionId,
        direction: TransferDirection.fromDb(row.direction),
        peerName: row.peerName,
        peerOs: row.peerOs,
        albumId: row.albumId,
        albumTitle: row.albumTitle,
        contentFingerprint: row.contentFingerprint,
        state: row.state,
        resumeFileIndex: row.resumeFileIndex,
        resumeByteOffset: row.resumeByteOffset,
        totalBytes: row.totalBytes,
        bytesTransferred: row.bytesTransferred,
        stagingDir: row.stagingDir,
        manifestJson: row.manifestJson,
        errorCode: row.errorCode,
        errorMessage: row.errorMessage,
        createdAt: _fromUtcMs(row.createdAt),
        updatedAt: _fromUtcMs(row.updatedAt),
        expiresAt: _fromUtcMs(row.expiresAt),
      );
}

/// Drift-backed implementation of [PlaylistRepository] (`playlists` + `playlist_tracks`).
class DriftPlaylistRepository implements PlaylistRepository {
  DriftPlaylistRepository(this._db);

  final AppDatabase _db;

  @override
  Stream<List<Playlist>> watchPlaylists() {
    final query = _db.customSelect(
      '''
      SELECT
        p.id,
        p.name,
        p.description,
        p.cover_path,
        p.created_at,
        p.updated_at,
        COUNT(pt.id) AS track_count,
        (
          SELECT al.cover_path
          FROM playlist_tracks pt2
          INNER JOIN tracks t2 ON t2.id = pt2.track_id
          INNER JOIN albums al ON al.id = t2.album_id
          WHERE pt2.playlist_id = p.id AND al.cover_path IS NOT NULL
          ORDER BY pt2.position ASC
          LIMIT 1
        ) AS first_cover_path
      FROM playlists p
      LEFT JOIN playlist_tracks pt ON pt.playlist_id = p.id
      GROUP BY p.id
      ORDER BY p.updated_at DESC, LOWER(p.name) ASC
      ''',
      readsFrom: {_db.playlists, _db.playlistTracks, _db.tracks, _db.albums},
    );
    return query.watch().map((rows) => rows.map(_mapPlaylistRow).toList());
  }

  @override
  Stream<PlaylistDetail?> watchPlaylist(String playlistId) {
    final query = _db.customSelect(
      '''
      SELECT
        p.id,
        p.name,
        p.description,
        p.cover_path,
        p.created_at,
        p.updated_at,
        COUNT(pt.id) AS track_count,
        (
          SELECT al.cover_path
          FROM playlist_tracks pt2
          INNER JOIN tracks t2 ON t2.id = pt2.track_id
          INNER JOIN albums al ON al.id = t2.album_id
          WHERE pt2.playlist_id = p.id AND al.cover_path IS NOT NULL
          ORDER BY pt2.position ASC
          LIMIT 1
        ) AS first_cover_path
      FROM playlists p
      LEFT JOIN playlist_tracks pt ON pt.playlist_id = p.id
      WHERE p.id = ?
      GROUP BY p.id
      ''',
      variables: [Variable.withString(playlistId)],
      readsFrom: {
        _db.playlists,
        _db.playlistTracks,
        _db.tracks,
        _db.albums,
        _db.artists,
      },
    );
    return query.watchSingleOrNull().asyncMap((row) async {
      if (row == null) return null;
      return _buildPlaylistDetail(row);
    });
  }

  @override
  Future<PlaylistDetail?> getPlaylist(String playlistId) async {
    final row = await _db.customSelect(
      '''
      SELECT
        p.id,
        p.name,
        p.description,
        p.cover_path,
        p.created_at,
        p.updated_at,
        COUNT(pt.id) AS track_count,
        (
          SELECT al.cover_path
          FROM playlist_tracks pt2
          INNER JOIN tracks t2 ON t2.id = pt2.track_id
          INNER JOIN albums al ON al.id = t2.album_id
          WHERE pt2.playlist_id = p.id AND al.cover_path IS NOT NULL
          ORDER BY pt2.position ASC
          LIMIT 1
        ) AS first_cover_path
      FROM playlists p
      LEFT JOIN playlist_tracks pt ON pt.playlist_id = p.id
      WHERE p.id = ?
      GROUP BY p.id
      ''',
      variables: [Variable.withString(playlistId)],
    ).getSingleOrNull();
    if (row == null) return null;
    return _buildPlaylistDetail(row);
  }

  @override
  Future<Playlist> createPlaylist({
    required String name,
    String? description,
  }) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(name, 'name', 'must not be empty');
    }
    final id = _uuid.v4();
    final nowMs = _nowUtcMs();
    final desc = description?.trim();
    await _db.into(_db.playlists).insert(
          PlaylistsCompanion.insert(
            id: id,
            name: trimmed,
            description: Value(desc == null || desc.isEmpty ? null : desc),
            createdAt: nowMs,
            updatedAt: nowMs,
          ),
        );
    return Playlist(
      id: id,
      name: trimmed,
      description: desc == null || desc.isEmpty ? null : desc,
      createdAt: _fromUtcMs(nowMs),
      updatedAt: _fromUtcMs(nowMs),
    );
  }

  @override
  Future<Playlist> updatePlaylist(
    String playlistId, {
    required String name,
    String? description,
  }) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw ArgumentError.value(name, 'name', 'must not be empty');
    }
    final nowMs = _nowUtcMs();
    final desc = description?.trim();
    await (_db.update(_db.playlists)..where((p) => p.id.equals(playlistId)))
        .write(
      PlaylistsCompanion(
        name: Value(trimmed),
        description: Value(desc == null || desc.isEmpty ? null : desc),
        updatedAt: Value(nowMs),
      ),
    );
    return (await getPlaylist(playlistId))!.playlist;
  }

  @override
  Future<void> deletePlaylist(String playlistId) async {
    await (_db.delete(_db.playlists)..where((p) => p.id.equals(playlistId)))
        .go();
  }

  @override
  Future<void> addTracksToPlaylist(
    String playlistId,
    List<String> trackIds,
  ) async {
    if (trackIds.isEmpty) return;
    final nowMs = _nowUtcMs();
    await _db.transaction(() async {
      final maxRow = await _db.customSelect(
        'SELECT COALESCE(MAX(position), -1) AS max_pos FROM playlist_tracks WHERE playlist_id = ?',
        variables: [Variable.withString(playlistId)],
      ).getSingle();
      var nextPos = maxRow.read<int>('max_pos') + 1;

      await _db.batch((batch) {
        for (final trackId in trackIds) {
          batch.insert(
            _db.playlistTracks,
            PlaylistTracksCompanion.insert(
              id: _uuid.v4(),
              playlistId: playlistId,
              trackId: trackId,
              position: nextPos++,
              addedAt: nowMs,
            ),
          );
        }
      });

      await (_db.update(_db.playlists)..where((p) => p.id.equals(playlistId)))
          .write(PlaylistsCompanion(updatedAt: Value(nowMs)));
    });
  }

  @override
  Future<void> removeTrackFromPlaylist(String entryId) async {
    final row = await (_db.select(_db.playlistTracks)
          ..where((pt) => pt.id.equals(entryId)))
        .getSingleOrNull();
    if (row == null) return;
    final nowMs = _nowUtcMs();
    await _db.transaction(() async {
      await (_db.delete(_db.playlistTracks)
            ..where((pt) => pt.id.equals(entryId)))
          .go();
      await (_db.update(_db.playlists)
            ..where((p) => p.id.equals(row.playlistId)))
          .write(PlaylistsCompanion(updatedAt: Value(nowMs)));
    });
  }

  @override
  Future<void> reorderPlaylistTracks(
    String playlistId,
    List<String> orderedEntryIds,
  ) async {
    final nowMs = _nowUtcMs();
    await _db.transaction(() async {
      var pos = 0;
      for (final entryId in orderedEntryIds) {
        await (_db.update(_db.playlistTracks)
              ..where(
                (pt) =>
                    pt.id.equals(entryId) & pt.playlistId.equals(playlistId),
              ))
            .write(PlaylistTracksCompanion(position: Value(pos++)));
      }
      await (_db.update(_db.playlists)..where((p) => p.id.equals(playlistId)))
          .write(PlaylistsCompanion(updatedAt: Value(nowMs)));
    });
  }

  Future<PlaylistDetail> _buildPlaylistDetail(QueryRow row) async {
    final playlist = _mapPlaylistRow(row);
    final entryRows = await _db.customSelect(
      '''
      SELECT
        pt.id AS entry_id,
        pt.playlist_id,
        pt.position,
        pt.added_at,
        t.id AS track_id,
        t.album_id,
        t.disc_number,
        t.track_number,
        t.title AS track_title,
        t.duration_ms,
        t.file_path,
        t.mime_type,
        t.file_size_bytes,
        t.sha256,
        al.title AS album_title,
        al.cover_path AS album_cover_path,
        ar.name AS artist_name
      FROM playlist_tracks pt
      INNER JOIN tracks t ON t.id = pt.track_id
      INNER JOIN albums al ON al.id = t.album_id
      INNER JOIN artists ar ON ar.id = al.artist_id
      WHERE pt.playlist_id = ?
      ORDER BY pt.position ASC, pt.added_at ASC
      ''',
      variables: [Variable.withString(playlist.id)],
    ).get();

    final entries = entryRows
        .map(
          (r) => PlaylistTrackEntry(
            entryId: r.read<String>('entry_id'),
            playlistId: r.read<String>('playlist_id'),
            position: r.read<int>('position'),
            addedAt: _fromUtcMs(r.read<int>('added_at')),
            albumTitle: r.read<String>('album_title'),
            artistName: r.read<String>('artist_name'),
            coverPath: r.readNullable<String>('album_cover_path'),
            track: Track(
              id: r.read<String>('track_id'),
              albumId: r.read<String>('album_id'),
              discNumber: r.read<int>('disc_number'),
              trackNumber: r.read<int>('track_number'),
              title: r.read<String>('track_title'),
              durationMs: r.read<int>('duration_ms'),
              filePath: r.read<String>('file_path'),
              mimeType: r.read<String>('mime_type'),
              fileSizeBytes: r.read<int>('file_size_bytes'),
              sha256: r.read<String>('sha256'),
            ),
          ),
        )
        .toList(growable: false);

    return PlaylistDetail(playlist: playlist, entries: entries);
  }

  Playlist _mapPlaylistRow(QueryRow row) {
    final explicitCover = row.readNullable<String>('cover_path');
    final firstCover = row.readNullable<String>('first_cover_path');
    return Playlist(
      id: row.read<String>('id'),
      name: row.read<String>('name'),
      description: row.readNullable<String>('description'),
      coverPath: explicitCover ?? firstCover,
      trackCount: row.read<int>('track_count'),
      createdAt: _fromUtcMs(row.read<int>('created_at')),
      updatedAt: _fromUtcMs(row.read<int>('updated_at')),
    );
  }
}

/// Runs startup GC across SQLite expired sessions + `incoming/` + `library/`.
Future<StorageGcReport> runBurnDropStartupGc({
  required LibraryStorage storage,
  required DriftLibraryRepository libraryRepo,
  required TransferSessionRepository sessionRepo,
  DateTime? now,
}) async {
  await sessionRepo.purgeExpired(now: now);
  final resumable = await sessionRepo.listResumable(now: now);
  final activeStagingDirs = <String>{
    for (final s in resumable)
      if (s.stagingDir != null && s.stagingDir!.isNotEmpty)
        s.stagingDir!
      else
        s.sessionId,
  };
  final committedAlbumIds = await libraryRepo.listCommittedAlbumIds();
  return storage.runStartupGarbageCollection(
    activeSessionIds: activeStagingDirs,
    committedAlbumIds: committedAlbumIds,
  );
}
