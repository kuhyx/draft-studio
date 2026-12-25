/// The PNG decoder behind the pixel checks: every scanline filter, round trip.
@Tags(['live'])
library;

import 'dart:io';
import 'dart:math';

import 'package:test/test.dart';

import 'pngread.dart';

const bpp = 3;

/// The PNG encoder side of one scanline.
List<int> _filter(int kind, List<int> line, List<int> prev) => [
  kind,
  for (var i = 0; i < line.length; i++)
    () {
      final a = i >= bpp ? line[i - bpp] : 0;
      final b = prev[i];
      final c = i >= bpp ? prev[i - bpp] : 0;
      final predicted = [0, a, b, (a + b) ~/ 2, paeth(a, b, c)][kind];
      return (line[i] - predicted) & 0xFF;
    }(),
];

List<int> _be(int v) => [
  for (final shift in [24, 16, 8, 0]) (v >> shift) & 0xFF,
];

/// A PNG of [rows]; the decoder reads no checksums, so they are zeros.
List<int> _png(List<List<int>> rows, List<int> kinds) {
  List<int> chunk(String tag, List<int> body) => [
    ..._be(body.length),
    ...tag.codeUnits,
    ...body,
    ..._be(0),
  ];
  var prev = List<int>.filled(rows.first.length, 0);
  final raw = <int>[];
  for (var i = 0; i < rows.length; i++) {
    raw.addAll(_filter(kinds[i], rows[i], prev));
    prev = rows[i];
  }
  return [
    ...[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A],
    ...chunk('IHDR', [
      ..._be(rows.first.length ~/ bpp),
      ..._be(rows.length),
      ...[8, 2, 0, 0, 0],
    ]),
    ...chunk('IDAT', zlib.encode(raw)),
    ...chunk('IEND', const []),
  ];
}

void main() {
  for (var seed = 0; seed < 5; seed++) {
    test('decode round trips every filter, seed $seed', () {
      final rng = Random(seed);
      final rows = [
        for (var r = 0; r < 10; r++)
          [for (var i = 0; i < 7 * bpp; i++) rng.nextInt(256)],
      ];
      final kinds = [
        for (final _ in rows) rng.nextInt(5),
        ...[0, 1, 2, 3, 4],
      ];
      rows.addAll(List.filled(5, rows.first));
      final image = decode(_png(rows, kinds));
      expect((image.width, image.height, image.bpp), (7, rows.length, bpp));
      expect(image.pixels, rows.expand((row) => row));
    });
  }

  test('counts', () {
    final red = [255, 0, 0, 255, 0, 0];
    final green = [20, 140, 60, 20, 140, 60];
    final blank = List.filled(6, 255);
    final data = _png([red, green, blank, red], [2, 2, 2, 4]);
    expect(redPixels(data), (2, 4, 4));
    expect(greenShare(data), 0.25);
  });
}
