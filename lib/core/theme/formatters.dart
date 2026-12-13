import 'package:intl/intl.dart';

/// Formats track or album [duration] as `m:ss` (or `h:mm:ss` when >= 1 hour).
String formatDuration(Duration duration) {
  final totalSeconds = duration.inSeconds < 0 ? 0 : duration.inSeconds;
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  final secStr = seconds.toString().padLeft(2, '0');
  if (hours > 0) {
    final minStr = minutes.toString().padLeft(2, '0');
    return '$hours:$minStr:$secStr';
  }
  return '$minutes:$secStr';
}

/// Formats byte counts cleanly for album sizes and transfer readouts.
String formatBytes(int bytes) {
  if (bytes < 0) return '0 B';
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(kb >= 100 ? 0 : 1)} KB';
  final mb = kb / 1024;
  if (mb < 1024) return '${mb.toStringAsFixed(mb >= 100 ? 0 : 1)} MB';
  final gb = mb / 1024;
  return '${gb.toStringAsFixed(2)} GB';
}

/// Formats throughput in MB/s for the live burn ring readout.
String formatSpeedMbPerSec(double megabytesPerSecond) {
  if (megabytesPerSecond <= 0) return '-- MB/s';
  if (megabytesPerSecond < 0.1) {
    final kbPerSec = megabytesPerSecond * 1024;
    return '${kbPerSec.toStringAsFixed(0)} KB/s';
  }
  return '${megabytesPerSecond.toStringAsFixed(1)} MB/s';
}

/// Formats remaining transfer ETA cleanly.
String formatEta(Duration? eta) {
  if (eta == null) return 'Calculating…';
  final secs = eta.inSeconds;
  if (secs <= 1) return '<1s left';
  if (secs < 60) return '${secs}s left';
  final mins = secs ~/ 60;
  final remSecs = secs % 60;
  return '${mins}m ${remSecs}s left';
}

/// Formats a burned-CD date (e.g. `Dec 13, 2026`).
String formatBurnDate(DateTime date) {
  return DateFormat.yMMMd().format(date.toLocal());
}

/// Canonical provenance string per `docs/PRD.md`:
/// `"Burned from <Name> • <Date>"`.
String formatBurnProvenance({
  required String? burnedFromName,
  required DateTime? burnedAt,
}) {
  final sender = (burnedFromName == null || burnedFromName.trim().isEmpty)
      ? 'a Friend'
      : burnedFromName.trim();
  if (burnedAt == null) {
    return 'Burned from $sender';
  }
  return 'Burned from $sender • ${formatBurnDate(burnedAt)}';
}

/// Formats a 6-digit SAS code as `123 456` for easy visual confirmation.
String formatSasCode(String sas) {
  final clean = sas.replaceAll(RegExp(r'\s+'), '');
  if (clean.length == 6) {
    return '${clean.substring(0, 3)} ${clean.substring(3)}';
  }
  return sas;
}
