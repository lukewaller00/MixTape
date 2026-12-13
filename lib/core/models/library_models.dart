import 'package:meta/meta.dart';

import 'sort_key_normalizer.dart';

/// Origin of an album in the local library.
enum AlbumSourceType {
  imported('imported'),
  burnedCd('burned_cd'),
  custom('custom');

  const AlbumSourceType(this.dbValue);

  /// Exact value stored in `albums.source_type`.
  final String dbValue;

  static AlbumSourceType fromDb(String value) => AlbumSourceType.values
      .firstWhere((e) => e.dbValue == value, orElse: () => AlbumSourceType.imported);
}

@immutable
class Artist {
  const Artist({
    required this.id,
    required this.name,
    required this.sortKey,
    required this.createdAt,
    this.albumCount = 0,
  });

  final String id;
  final String name;

  /// Normalized key from [computeArtistSortKey].
  final String sortKey;
  final DateTime createdAt;

  /// Computed dynamically via SQL `COUNT(albums.id)`.
  final int albumCount;

  /// Spine scrubber letter (`'A'`–`'Z'` or `'#'`).
  String get spineSection => computeSpineSection(sortKey);

  @override
  bool operator ==(Object other) =>
      other is Artist &&
      other.id == id &&
      other.name == name &&
      other.sortKey == sortKey &&
      other.albumCount == albumCount &&
      other.createdAt == createdAt;

  @override
  int get hashCode => Object.hash(id, name, sortKey, albumCount, createdAt);

  @override
  String toString() => 'Artist($name, sortKey: $sortKey, albums: $albumCount)';
}

@immutable
class Album {
  const Album({
    required this.id,
    required this.artistId,
    required this.artistName,
    required this.title,
    required this.sourceType,
    required this.contentFingerprint,
    required this.totalBytes,
    required this.createdAt,
    this.releaseYear,
    this.coverPath,
    this.burnedFromName,
    this.burnedAt,
    this.isSample = false,
    this.trackCount = 0,
  });

  final String id;
  final String artistId;

  /// Joined from `artists.name`.
  final String artistName;
  final String title;
  final int? releaseYear;

  /// POSIX-style path relative to `libraryRoot` (e.g. `<album_uuid>/cover.png`),
  /// resolved to an absolute `File` via `LibraryStorage.resolveLibraryFile`.
  final String? coverPath;
  final AlbumSourceType sourceType;

  /// Non-null when [sourceType] is [AlbumSourceType.burnedCd].
  final String? burnedFromName;
  final DateTime? burnedAt;
  final String contentFingerprint;
  final int totalBytes;
  final bool isSample;
  final DateTime createdAt;
  final int trackCount;

  bool get isBurnedCd => sourceType == AlbumSourceType.burnedCd;
  bool get isCustom => sourceType == AlbumSourceType.custom;

  @override
  bool operator ==(Object other) =>
      other is Album &&
      other.id == id &&
      other.artistId == artistId &&
      other.artistName == artistName &&
      other.title == title &&
      other.releaseYear == releaseYear &&
      other.coverPath == coverPath &&
      other.sourceType == sourceType &&
      other.burnedFromName == burnedFromName &&
      other.burnedAt == burnedAt &&
      other.contentFingerprint == contentFingerprint &&
      other.totalBytes == totalBytes &&
      other.isSample == isSample &&
      other.createdAt == createdAt &&
      other.trackCount == trackCount;

  @override
  int get hashCode => Object.hash(
        id,
        artistId,
        artistName,
        title,
        releaseYear,
        coverPath,
        sourceType,
        burnedFromName,
        burnedAt,
        contentFingerprint,
        totalBytes,
        isSample,
        createdAt,
        trackCount,
      );

  @override
  String toString() => 'Album($artistName – $title, $trackCount tracks)';
}

@immutable
class Track {
  const Track({
    required this.id,
    required this.albumId,
    required this.title,
    required this.filePath,
    required this.mimeType,
    required this.fileSizeBytes,
    required this.sha256,
    this.discNumber = 1,
    this.trackNumber = 1,
    this.durationMs = 0,
  });

  final String id;
  final String albumId;
  final int discNumber;
  final int trackNumber;
  final String title;
  final int durationMs;

  /// POSIX-style path relative to `libraryRoot`
  /// (e.g. `<album_uuid>/tracks/01_01_tape_warmup.wav`).
  final String filePath;
  final String mimeType;
  final int fileSizeBytes;

  /// 64-character lowercase hex SHA-256 of the file bytes.
  final String sha256;

  Duration get duration => Duration(milliseconds: durationMs);

  @override
  bool operator ==(Object other) =>
      other is Track &&
      other.id == id &&
      other.albumId == albumId &&
      other.discNumber == discNumber &&
      other.trackNumber == trackNumber &&
      other.title == title &&
      other.durationMs == durationMs &&
      other.filePath == filePath &&
      other.mimeType == mimeType &&
      other.fileSizeBytes == fileSizeBytes &&
      other.sha256 == sha256;

  @override
  int get hashCode => Object.hash(
        id,
        albumId,
        discNumber,
        trackNumber,
        title,
        durationMs,
        filePath,
        mimeType,
        fileSizeBytes,
        sha256,
      );

  @override
  String toString() => 'Track($discNumber-$trackNumber $title)';
}

/// An album together with its artist and ordered tracks
/// (`disc_number ASC, track_number ASC, LOWER(title) ASC`).
@immutable
class AlbumDetail {
  const AlbumDetail({
    required this.album,
    required this.artist,
    required this.tracks,
  });

  final Album album;
  final Artist artist;
  final List<Track> tracks;

  int get totalDurationMs => tracks.fold(0, (sum, t) => sum + t.durationMs);
}

/// One artist section on the A–Z CD shelf with its ordered albums
/// (`COALESCE(release_year, 9999) ASC, LOWER(title) ASC, created_at ASC`).
@immutable
class ArtistShelfSection {
  const ArtistShelfSection({required this.artist, required this.albums});

  final Artist artist;
  final List<Album> albums;

  /// Spine scrubber letter (`'A'`–`'Z'` or `'#'`).
  String get letter => artist.spineSection;
}

/// Persisted local preferences backed by the `app_settings` table.
@immutable
class AppSettings {
  const AppSettings({
    this.ignoreLeadingThe = true,
    this.deviceDisplayName = defaultDeviceDisplayName,
    this.burnSfxEnabled = true,
  });

  static const String keyIgnoreLeadingThe = 'ignore_leading_the';
  static const String keyDeviceDisplayName = 'device_display_name';
  static const String keyBurnSfxEnabled = 'burn_sfx_enabled';

  static const String defaultDeviceDisplayName = 'BurnDrop Phone';

  final bool ignoreLeadingThe;
  final String deviceDisplayName;
  final bool burnSfxEnabled;

  AppSettings copyWith({
    bool? ignoreLeadingThe,
    String? deviceDisplayName,
    bool? burnSfxEnabled,
  }) =>
      AppSettings(
        ignoreLeadingThe: ignoreLeadingThe ?? this.ignoreLeadingThe,
        deviceDisplayName: deviceDisplayName ?? this.deviceDisplayName,
        burnSfxEnabled: burnSfxEnabled ?? this.burnSfxEnabled,
      );

  @override
  bool operator ==(Object other) =>
      other is AppSettings &&
      other.ignoreLeadingThe == ignoreLeadingThe &&
      other.deviceDisplayName == deviceDisplayName &&
      other.burnSfxEnabled == burnSfxEnabled;

  @override
  int get hashCode =>
      Object.hash(ignoreLeadingThe, deviceDisplayName, burnSfxEnabled);
}

/// Cross-album user playlist (`playlists` table, v1.1).
@immutable
class Playlist {
  const Playlist({
    required this.id,
    required this.name,
    required this.createdAt,
    required this.updatedAt,
    this.description,
    this.coverPath,
    this.trackCount = 0,
  });

  final String id;
  final String name;
  final String? description;

  /// Optional POSIX-relative cover path under `libraryRoot` (e.g. from first track's album).
  final String? coverPath;
  final int trackCount;
  final DateTime createdAt;
  final DateTime updatedAt;

  @override
  bool operator ==(Object other) =>
      other is Playlist &&
      other.id == id &&
      other.name == name &&
      other.description == description &&
      other.coverPath == coverPath &&
      other.trackCount == trackCount &&
      other.createdAt == createdAt &&
      other.updatedAt == updatedAt;

  @override
  int get hashCode => Object.hash(
        id,
        name,
        description,
        coverPath,
        trackCount,
        createdAt,
        updatedAt,
      );
}

/// One track entry inside a [Playlist], joined with its source album/artist.
@immutable
class PlaylistTrackEntry {
  const PlaylistTrackEntry({
    required this.entryId,
    required this.playlistId,
    required this.position,
    required this.addedAt,
    required this.track,
    required this.albumTitle,
    required this.artistName,
    this.coverPath,
  });

  final String entryId;
  final String playlistId;
  final int position;
  final DateTime addedAt;
  final Track track;
  final String albumTitle;
  final String artistName;
  final String? coverPath;

  @override
  bool operator ==(Object other) =>
      other is PlaylistTrackEntry &&
      other.entryId == entryId &&
      other.playlistId == playlistId &&
      other.position == position &&
      other.addedAt == addedAt &&
      other.track == track &&
      other.albumTitle == albumTitle &&
      other.artistName == artistName &&
      other.coverPath == coverPath;

  @override
  int get hashCode => Object.hash(
        entryId,
        playlistId,
        position,
        addedAt,
        track,
        albumTitle,
        artistName,
        coverPath,
      );
}

/// A [Playlist] with its ordered cross-album entries (`position ASC`).
@immutable
class PlaylistDetail {
  const PlaylistDetail({
    required this.playlist,
    required this.entries,
  });

  final Playlist playlist;
  final List<PlaylistTrackEntry> entries;

  int get totalDurationMs =>
      entries.fold(0, (sum, e) => sum + e.track.durationMs);
}

/// Payload for universal album metadata & cover art editing (v1.1).
@immutable
class AlbumMetadataUpdate {
  const AlbumMetadataUpdate({
    required this.albumId,
    required this.title,
    required this.artistName,
    this.releaseYear,
    this.clearReleaseYear = false,
    this.newCoverSourcePath,
    this.clearCover = false,
  });

  final String albumId;
  final String title;
  final String artistName;
  final int? releaseYear;
  final bool clearReleaseYear;
  final String? newCoverSourcePath;
  final bool clearCover;
}

/// Payload for universal track metadata & on-disk filename editing (v1.1).
@immutable
class TrackMetadataUpdate {
  const TrackMetadataUpdate({
    required this.trackId,
    required this.title,
    required this.discNumber,
    required this.trackNumber,
    this.newFileName,
  });

  final String trackId;
  final String title;
  final int discNumber;
  final int trackNumber;

  /// Optional requested filename stem or filename; original audio extension is preserved.
  final String? newFileName;
}
