import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:burndrop/core/theme/album_palette.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

Future<File> _writeSolidPng(Directory dir, String name, Color color) async {
  const size = 16;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
    Paint()..color = color,
  );
  final picture = recorder.endRecording();
  final img = await picture.toImage(size, size);
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  picture.dispose();
  final file = File(p.join(dir.path, name));
  file.writeAsBytesSync(Uint8List.view(data!.buffer));
  return file;
}

void main() {
  test('AlbumVisualPalette.fromMetadata matches generativeCoverPaletteFor deterministically', () {
    final p1 = AlbumVisualPalette.fromMetadata('Cassette Horizons', 'Analog Drift');
    final p2 = AlbumVisualPalette.fromMetadata('Cassette Horizons', 'Analog Drift');
    expect(p1.base, p2.base);
    expect(p1.deep, p2.deep);
    expect(p1.accent, p2.accent);
    expect(p1.coverTop, generativeCoverPaletteFor('Cassette Horizons', 'Analog Drift')[0]);
  });

  test('AlbumVisualPalette.extractFromFile extracts matching hue family from PNG cover', () async {
    final tempDir = Directory.systemTemp.createTempSync('burndrop_palette_');
    addTearDown(() => tempDir.deleteSync(recursive: true));

    final tealPng = await _writeSolidPng(tempDir, 'teal.png', const Color(0xFF1E9E9A));
    final extracted = await AlbumVisualPalette.extractFromFile(tealPng);
    expect(extracted, isNotNull);

    final accentHsl = HSLColor.fromColor(extracted!.accent);
    final baseHsl = HSLColor.fromColor(extracted.base);
    // Teal hue lies around ~178°
    expect(accentHsl.hue, inInclusiveRange(155, 200));
    expect(baseHsl.hue, inInclusiveRange(155, 200));
    expect(baseHsl.lightness, inInclusiveRange(0.13, 0.24));
  });
}
