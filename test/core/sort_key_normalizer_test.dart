import 'package:burndrop/core/models/sort_key_normalizer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('computeArtistSortKey & computeSpineSection (ARCHITECTURE.md §5)', () {
    // Exact 9 locked test vectors from docs/ARCHITECTURE.md §5
    const vectors = <(String, bool, String, String)>[
      ('Analog Drift', true, 'analog drift', 'A'),
      ('Björkholm Trio', true, 'bjorkholm trio', 'B'),
      ('The Midnight Press', true, 'midnight press', 'M'),
      ('The Midnight Press', false, 'the midnight press', 'T'),
      ('The', true, 'the', 'T'),
      ('The 1975', true, '1975', '#'),
      ('2Pac', true, '2pac', '#'),
      ('  Édith   Piaf ', true, 'edith piaf', 'E'),
      ('', true, 'unknown artist', 'U'),
      ('   ', true, 'unknown artist', 'U'),
    ];

    for (final (rawName, ignoreThe, expectedKey, expectedSection) in vectors) {
      test('"$rawName" (ignoreLeadingThe=$ignoreThe) -> "$expectedKey" [$expectedSection]', () {
        final key = computeArtistSortKey(rawName, ignoreLeadingThe: ignoreThe);
        expect(key, expectedKey);
        expect(computeSpineSection(key), expectedSection);
        expect(
          SortKeyNormalizer.computeArtistSortKey(
            rawName,
            ignoreLeadingThe: ignoreThe,
          ),
          expectedKey,
        );
        expect(SortKeyNormalizer.computeSpineSection(key), expectedSection);
      });
    }

    test('folds combining diacritics and Latin ligatures deterministically', () {
      // NFD decomposed "e\u0301" + precomposed ligatures
      expect(computeArtistSortKey('Cafe\u0301 Tacvba'), 'cafe tacvba');
      expect(computeArtistSortKey('Æon Flux'), 'aeon flux');
      expect(computeArtistSortKey('Œdipus'), 'oedipus');
      expect(computeArtistSortKey('Großstadt'), 'grossstadt');
      expect(computeArtistSortKey('Þór'), 'thor');
      expect(computeArtistSortKey('Łódź'), 'lodz');
    });

    test('strips leading enclosing quotes only, preserving band symbols', () {
      expect(computeArtistSortKey('"The Strokes"'), 'strokes"');
      expect(computeSpineSection(computeArtistSortKey('"The Strokes"')), 'S');
      expect(computeArtistSortKey('“Weird Al”'), 'weird al”');
      expect(computeArtistSortKey('!!!'), '!!!');
      expect(computeSpineSection(computeArtistSortKey('!!!')), '#');
      expect(computeArtistSortKey('+44'), '+44');
      expect(computeSpineSection(computeArtistSortKey('+44')), '#');
    });

    test('orders A-Z before # with deterministic tie-breakers', () {
      final artists = [
        (id: '3', name: '2Pac', key: computeArtistSortKey('2Pac')),
        (id: '2', name: 'Zero Signal', key: computeArtistSortKey('Zero Signal')),
        (id: '1', name: 'Analog Drift', key: computeArtistSortKey('Analog Drift')),
        (id: '4', name: '!!!', key: computeArtistSortKey('!!!')),
        (id: '6', name: 'Björk', key: computeArtistSortKey('Björk')),
        (id: '5', name: 'Bjork', key: computeArtistSortKey('Bjork')),
      ];

      artists.sort(
        (a, b) => compareArtistSortKeys(
          a.key,
          b.key,
          nameA: a.name,
          nameB: b.name,
          idA: a.id,
          idB: b.id,
        ),
      );

      expect(
        artists.map((a) => a.name).toList(),
        ['Analog Drift', 'Bjork', 'Björk', 'Zero Signal', '!!!', '2Pac'],
      );
      expect(kSpineSections.first, 'A');
      expect(kSpineSections.last, '#');
    });
  });
}
