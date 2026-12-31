import 'package:meta/meta.dart';

/// A single lyric line with an optional millisecond timestamp (synced LRC)
/// or `null` for plain unsynced lyrics.
@immutable
class LyricLine {
  const LyricLine({
    required this.text,
    this.timestampMs,
  });

  final int? timestampMs;
  final String text;

  bool get isSynced => timestampMs != null;

  /// Returns the effective timestamp after applying a track-level [offsetMs],
  /// clamped cleanly to `[0, 86400000]`.
  int? effectiveTimestampMs(int offsetMs) {
    final raw = timestampMs;
    if (raw == null) return null;
    return (raw + offsetMs).clamp(0, 86400000);
  }

  LyricLine copyWith({
    int? timestampMs,
    bool clearTimestamp = false,
    String? text,
  }) {
    return LyricLine(
      timestampMs: clearTimestamp ? null : (timestampMs ?? this.timestampMs),
      text: text ?? this.text,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is LyricLine &&
      other.timestampMs == timestampMs &&
      other.text == text;

  @override
  int get hashCode => Object.hash(timestampMs, text);

  @override
  String toString() => timestampMs == null
      ? 'LyricLine("$text")'
      : 'LyricLine(${TrackLyrics.formatLrcTimestamp(timestampMs!)} "$text")';
}

/// Stored synced (LRC) or plain lyrics for a single track inside BurnDrop.
@immutable
class TrackLyrics {
  const TrackLyrics({
    required this.trackId,
    required this.albumId,
    required this.lines,
    required this.updatedAt,
    this.offsetMs = 0,
    this.source,
  });

  final String trackId;
  final String albumId;
  final List<LyricLine> lines;

  /// Track-level sync offset in milliseconds (`+` delays lyrics, `-` advances).
  final int offsetMs;

  /// Optional provenance tag (e.g. `'lrclib'`, `'manual'`, `'local'`).
  final String? source;
  final DateTime updatedAt;

  bool get isSynced => lines.any((l) => l.timestampMs != null);
  bool get isEmpty => lines.isEmpty;

  /// Index of the latest timestamped line whose effective timestamp is
  /// `<= position`, or `-1` when unsynced or before the first lyric line.
  int activeLineIndexAt(Duration position) {
    if (!isSynced || lines.isEmpty) return -1;
    final posMs = position.inMilliseconds;
    var active = -1;
    var bestTs = -1;
    for (var i = 0; i < lines.length; i++) {
      final ts = lines[i].effectiveTimestampMs(offsetMs);
      if (ts == null) continue;
      if (ts <= posMs && ts >= bestTs) {
        bestTs = ts;
        active = i;
      }
    }
    return active;
  }

  /// Formats milliseconds as `mm:ss.xx` (LRC hundredths precision).
  static String formatLrcTimestamp(int ms) {
    final safe = ms.clamp(0, 86400000);
    final minutes = safe ~/ 60000;
    final seconds = (safe % 60000) ~/ 1000;
    final hundredths = (safe % 1000) ~/ 10;
    return '${minutes.toString().padLeft(2, '0')}:'
        '${seconds.toString().padLeft(2, '0')}.'
        '${hundredths.toString().padLeft(2, '0')}';
  }

  /// Serializes back to standard LRC text (preserving `[offset:]` when non-zero).
  String toLrcString() {
    final buffer = StringBuffer();
    if (offsetMs != 0) {
      buffer.writeln('[offset:$offsetMs]');
    }
    for (final line in lines) {
      final ts = line.timestampMs;
      if (ts != null) {
        buffer.writeln('[${formatLrcTimestamp(ts)}] ${line.text}');
      } else {
        buffer.writeln(line.text);
      }
    }
    return buffer.toString().trimRight();
  }

  static final RegExp _offsetRegex = RegExp(
    r'^\[offset:\s*([+-]?\d+)\s*\]$',
    caseSensitive: false,
  );
  static final RegExp _metaTagRegex = RegExp(
    r'^\[(ti|ar|al|by|length|re|ve):.*\]$',
    caseSensitive: false,
  );
  static final RegExp _timestampRegex = RegExp(
    r'\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]',
  );

  /// Parses standard LRC (supporting `[offset:±ms]`, multi-timestamp lines, and
  /// 2- or 3-digit fractional seconds) or plain text lyrics.
  factory TrackLyrics.parseLrc({
    required String trackId,
    required String albumId,
    required String rawLrc,
    String? source,
    DateTime? updatedAt,
  }) {
    final normalized = rawLrc.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final rawLines = normalized.split('\n');

    var offsetMs = 0;
    final syncedEntries = <LyricLine>[];
    final plainEntries = <LyricLine>[];

    for (final raw in rawLines) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) continue;

      final offsetMatch = _offsetRegex.firstMatch(trimmed);
      if (offsetMatch != null) {
        offsetMs = int.tryParse(offsetMatch.group(1) ?? '0') ?? 0;
        continue;
      }
      if (_metaTagRegex.hasMatch(trimmed)) {
        continue;
      }

      final matches = _timestampRegex.allMatches(trimmed).toList();
      if (matches.isNotEmpty && matches.first.start == 0) {
        var lastEnd = 0;
        final timestamps = <int>[];
        for (final match in matches) {
          if (match.start != lastEnd) break;
          final mins = int.tryParse(match.group(1) ?? '0') ?? 0;
          final secs = int.tryParse(match.group(2) ?? '0') ?? 0;
          final fracRaw = match.group(3) ?? '0';
          final fracMs = switch (fracRaw.length) {
            0 => 0,
            1 => (int.tryParse(fracRaw) ?? 0) * 100,
            2 => (int.tryParse(fracRaw) ?? 0) * 10,
            _ => int.tryParse(fracRaw.substring(0, 3)) ?? 0,
          };
          timestamps.add(mins * 60000 + secs * 1000 + fracMs);
          lastEnd = match.end;
        }
        final text = trimmed.substring(lastEnd).trim();
        for (final ts in timestamps) {
          syncedEntries.add(LyricLine(timestampMs: ts, text: text));
        }
      } else {
        plainEntries.add(LyricLine(text: trimmed));
      }
    }

    List<LyricLine> finalLines;
    if (syncedEntries.isNotEmpty) {
      syncedEntries.sort(
        (a, b) => (a.timestampMs ?? 0).compareTo(b.timestampMs ?? 0),
      );
      finalLines = List<LyricLine>.unmodifiable(syncedEntries);
    } else {
      finalLines = List<LyricLine>.unmodifiable(plainEntries);
    }

    return TrackLyrics(
      trackId: trackId,
      albumId: albumId,
      lines: finalLines,
      offsetMs: offsetMs,
      source: source,
      updatedAt: updatedAt ?? DateTime.now().toUtc(),
    );
  }

  TrackLyrics copyWith({
    List<LyricLine>? lines,
    int? offsetMs,
    String? source,
    DateTime? updatedAt,
  }) {
    return TrackLyrics(
      trackId: trackId,
      albumId: albumId,
      lines: lines ?? this.lines,
      offsetMs: offsetMs ?? this.offsetMs,
      source: source ?? this.source,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

/// Progress tick emitted while downloading lyrics for an entire album.
@immutable
class AlbumLyricsDownloadProgress {
  const AlbumLyricsDownloadProgress({
    required this.completed,
    required this.total,
    required this.downloaded,
    required this.currentTrackTitle,
  });

  final int completed;
  final int total;
  final int downloaded;
  final String currentTrackTitle;
}

/// Final summary of a batch album lyrics download.
@immutable
class AlbumLyricsDownloadResult {
  const AlbumLyricsDownloadResult({
    required this.downloadedCount,
    required this.skippedCount,
    required this.notFoundCount,
    required this.failedCount,
    required this.totalCount,
  });

  final int downloadedCount;
  final int skippedCount;
  final int notFoundCount;
  final int failedCount;
  final int totalCount;
}
