/// Deterministic A–Z artist `sort_key` normalization and spine section bucketing.
///
/// Implements the exact contract in `docs/ARCHITECTURE.md` §5:
/// 1. Trim whitespace; empty/whitespace-only normalizes as `"Unknown Artist"`.
/// 2. Collapse Unicode whitespace runs (`\s+`) to a single ASCII space.
/// 3. Remove combining diacritical marks (`[\u0300-\u036F]`) and fold
///    precomposed Latin characters & ligatures deterministically to ASCII.
/// 4. Convert to lowercase.
/// 5. Strip leading enclosing quote characters (`"`, `'`, `“`, `‘`) only when
///    followed by non-whitespace characters, then re-trim.
/// 6. If [ignoreLeadingThe] is true and string starts with `"the "` with
///    `length > 4`, drop the leading `"the "` and trim left.
/// 7. [computeSpineSection] returns `'A'`–`'Z'` for ASCII letters, else `'#'`.
///    Letters `A`–`Z` always precede `'#'`.
library;

const String kUnknownArtistName = 'Unknown Artist';
const String kNonAlphaSpineSection = '#';

/// Spine scrubber sections in canonical display order (`A`–`Z`, then `#`).
const List<String> kSpineSections = [
  'A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J', 'K', 'L', 'M',
  'N', 'O', 'P', 'Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z',
  '#',
];

const Map<String, String> _latinFoldMap = {
  // A
  'À': 'a', 'Á': 'a', 'Â': 'a', 'Ã': 'a', 'Ä': 'a', 'Å': 'a',
  'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a',
  'Ā': 'a', 'ā': 'a', 'Ă': 'a', 'ă': 'a', 'Ą': 'a', 'ą': 'a',
  // C
  'Ç': 'c', 'ç': 'c', 'Ć': 'c', 'ć': 'c', 'Ĉ': 'c', 'ĉ': 'c',
  'Ċ': 'c', 'ċ': 'c', 'Č': 'c', 'č': 'c',
  // D
  'Ð': 'd', 'ð': 'd', 'Ď': 'd', 'ď': 'd', 'Đ': 'd', 'đ': 'd',
  // E
  'È': 'e', 'É': 'e', 'Ê': 'e', 'Ë': 'e',
  'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e',
  'Ē': 'e', 'ē': 'e', 'Ĕ': 'e', 'ĕ': 'e', 'Ė': 'e', 'ė': 'e',
  'Ę': 'e', 'ę': 'e', 'Ě': 'e', 'ě': 'e',
  // G
  'Ĝ': 'g', 'ĝ': 'g', 'Ğ': 'g', 'ğ': 'g', 'Ġ': 'g', 'ġ': 'g', 'Ģ': 'g', 'ģ': 'g',
  // H
  'Ĥ': 'h', 'ĥ': 'h', 'Ħ': 'h', 'ħ': 'h',
  // I
  'Ì': 'i', 'Í': 'i', 'Î': 'i', 'Ï': 'i',
  'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i',
  'Ĩ': 'i', 'ĩ': 'i', 'Ī': 'i', 'ī': 'i', 'Ĭ': 'i', 'ĭ': 'i',
  'Į': 'i', 'į': 'i', 'İ': 'i', 'ı': 'i',
  // J / K
  'Ĵ': 'j', 'ĵ': 'j', 'Ķ': 'k', 'ķ': 'k',
  // L
  'Ĺ': 'l', 'ĺ': 'l', 'Ļ': 'l', 'ļ': 'l', 'Ľ': 'l', 'ľ': 'l',
  'Ŀ': 'l', 'ŀ': 'l', 'Ł': 'l', 'ł': 'l',
  // N
  'Ñ': 'n', 'ñ': 'n', 'Ń': 'n', 'ń': 'n', 'Ņ': 'n', 'ņ': 'n', 'Ň': 'n', 'ň': 'n',
  // O
  'Ò': 'o', 'Ó': 'o', 'Ô': 'o', 'Õ': 'o', 'Ö': 'o', 'Ø': 'o',
  'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o', 'ø': 'o',
  'Ō': 'o', 'ō': 'o', 'Ŏ': 'o', 'ŏ': 'o', 'Ő': 'o', 'ő': 'o',
  // R
  'Ŕ': 'r', 'ŕ': 'r', 'Ŗ': 'r', 'ŗ': 'r', 'Ř': 'r', 'ř': 'r',
  // S
  'Ś': 's', 'ś': 's', 'Ŝ': 's', 'ŝ': 's', 'Ş': 's', 'ş': 's', 'Š': 's', 'š': 's',
  // T
  'Ţ': 't', 'ţ': 't', 'Ť': 't', 'ť': 't', 'Ŧ': 't', 'ŧ': 't',
  // U
  'Ù': 'u', 'Ú': 'u', 'Û': 'u', 'Ü': 'u',
  'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u',
  'Ũ': 'u', 'ũ': 'u', 'Ū': 'u', 'ū': 'u', 'Ŭ': 'u', 'ŭ': 'u',
  'Ů': 'u', 'ů': 'u', 'Ű': 'u', 'ű': 'u', 'Ų': 'u', 'ų': 'u',
  // W / Y / Z
  'Ŵ': 'w', 'ŵ': 'w',
  'Ý': 'y', 'ý': 'y', 'ÿ': 'y', 'Ÿ': 'y', 'Ŷ': 'y', 'ŷ': 'y',
  'Ź': 'z', 'ź': 'z', 'Ż': 'z', 'ż': 'z', 'Ž': 'z', 'ž': 'z',
  // Ligatures & special letters
  'Æ': 'ae', 'æ': 'ae',
  'Œ': 'oe', 'œ': 'oe',
  'ß': 'ss',
  'Þ': 'th', 'þ': 'th',
};

final RegExp _unicodeWhitespace = RegExp(r'\s+');
final RegExp _combiningDiacritics = RegExp(r'[\u0300-\u036F]');
const Set<String> _leadingQuotes = {'"', "'", '\u201C', '\u2018'};

/// Strips combining diacritical marks and folds precomposed Latin characters
/// and ligatures to deterministic ASCII equivalents.
String foldLatinDiacritics(String input) {
  final stripped = input.replaceAll(_combiningDiacritics, '');
  final buffer = StringBuffer();
  for (final rune in stripped.runes) {
    final ch = String.fromCharCode(rune);
    buffer.write(_latinFoldMap[ch] ?? ch);
  }
  return buffer.toString();
}

/// Computes the deterministic artist `sort_key` per `docs/ARCHITECTURE.md` §5.
String computeArtistSortKey(String rawName, {bool ignoreLeadingThe = true}) {
  // 1. Trim + fallback
  final trimmed = rawName.trim();
  if (trimmed.isEmpty) {
    return 'unknown artist';
  }

  // 2. Collapse whitespace
  final collapsed = trimmed.replaceAll(_unicodeWhitespace, ' ');

  // 3. Fold diacritics & ligatures + 4. Case fold
  var normalized = foldLatinDiacritics(collapsed).toLowerCase();

  // 5. Strip leading enclosing quote characters only if followed by non-whitespace
  var start = 0;
  while (start < normalized.length && _leadingQuotes.contains(normalized[start])) {
    start++;
  }
  if (start > 0 && start < normalized.length && normalized[start] != ' ') {
    normalized = normalized.substring(start).trim();
  }

  // 6. Leading "The " rule
  if (ignoreLeadingThe && normalized.startsWith('the ') && normalized.length > 4) {
    normalized = normalized.substring(4).trimLeft();
  }

  if (normalized.isEmpty) {
    return 'unknown artist';
  }
  return normalized;
}

/// Computes the spine scrubber section (`'A'`–`'Z'` or `'#'`) for [sortKey].
String computeSpineSection(String sortKey) {
  if (sortKey.isEmpty) return kNonAlphaSpineSection;
  final c = sortKey.codeUnitAt(0);
  if (c >= 0x61 && c <= 0x7A) {
    return String.fromCharCode(c - 0x20);
  }
  return kNonAlphaSpineSection;
}

/// Returns `true` when [sortKey] starts with an ASCII letter `a`–`z`.
bool isAlphabeticSortKey(String sortKey) {
  if (sortKey.isEmpty) return false;
  final c = sortKey.codeUnitAt(0);
  return c >= 0x61 && c <= 0x7A;
}

/// Canonical deduplication key stored in `artists.canonical_name` (`UNIQUE`).
///
/// Computed as trimmed, whitespace-collapsed lowercase name (`LOWER(TRIM(collapsed))`),
/// independent of `ignoreLeadingThe` so toggling "The " never causes UNIQUE collisions.
String computeArtistCanonicalName(String rawName) {
  final trimmed = rawName.trim();
  if (trimmed.isEmpty) {
    return 'unknown artist';
  }
  return trimmed.replaceAll(_unicodeWhitespace, ' ').toLowerCase();
}

/// Namespace class mirroring `docs/WORK_ORDERS.md` WO-1 naming.
abstract final class SortKeyNormalizer {
  static String computeArtistSortKey(
    String rawName, {
    bool ignoreLeadingThe = true,
  }) =>
      // Delegates to top-level function.
      _computeArtistSortKeyImpl(rawName, ignoreLeadingThe: ignoreLeadingThe);

  static String computeSpineSection(String sortKey) =>
      _computeSpineSectionImpl(sortKey);

  static String computeCanonicalName(String rawName) =>
      computeArtistCanonicalName(rawName);
}

String _computeArtistSortKeyImpl(
  String rawName, {
  bool ignoreLeadingThe = true,
}) =>
    computeArtistSortKey(rawName, ignoreLeadingThe: ignoreLeadingThe);

String _computeSpineSectionImpl(String sortKey) => computeSpineSection(sortKey);

/// Deterministic artist comparator matching SQL ordering:
/// `A`–`Z` before `#`, then `sort_key ASC`, then `LOWER(name) ASC`, then `id ASC`.
int compareArtistSortKeys(
  String sortKeyA,
  String sortKeyB, {
  String nameA = '',
  String nameB = '',
  String idA = '',
  String idB = '',
}) {
  final bucketA = isAlphabeticSortKey(sortKeyA) ? 0 : 1;
  final bucketB = isAlphabeticSortKey(sortKeyB) ? 0 : 1;
  if (bucketA != bucketB) return bucketA.compareTo(bucketB);
  final byKey = sortKeyA.compareTo(sortKeyB);
  if (byKey != 0) return byKey;
  final byName = nameA.toLowerCase().compareTo(nameB.toLowerCase());
  if (byName != 0) return byName;
  return idA.compareTo(idB);
}
