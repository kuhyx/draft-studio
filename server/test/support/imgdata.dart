/// Tiny image bytes built in code, so no binary fixture enters the repo.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

int _crc32(List<int> bytes) {
  var crc = 0xFFFFFFFF;
  for (final byte in bytes) {
    crc ^= byte;
    for (var i = 0; i < 8; i++) {
      crc = (crc & 1) == 1 ? (crc >> 1) ^ 0xEDB88320 : crc >> 1;
    }
  }
  return crc ^ 0xFFFFFFFF;
}

List<int> _u32(int value) =>
    (ByteData(4)..setUint32(0, value)).buffer.asUint8List();

/// A valid truecolor PNG of one solid colour.
Uint8List png({
  int width = 4,
  int height = 3,
  List<int> rgb = const [200, 60, 20],
}) {
  List<int> chunk(String kind, List<int> data) {
    final body = [...ascii.encode(kind), ...data];
    return [..._u32(data.length), ...body, ..._u32(_crc32(body))];
  }

  final row = [0, for (var i = 0; i < width; i++) ...rgb];
  return Uint8List.fromList([
    ...[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A],
    ...chunk('IHDR', [..._u32(width), ..._u32(height), 8, 2, 0, 0, 0]),
    ...chunk('IDAT', zlib.encode([for (var i = 0; i < height; i++) ...row])),
    ...chunk('IEND', const []),
  ]);
}

/// Only the magic bytes matter to the sniffer; the rest is filler.
final Uint8List jpeg = Uint8List.fromList([
  ...[0xFF, 0xD8, 0xFF, 0xE0],
  ...List.filled(16, 0),
]);

/// A GIF header and filler.
final Uint8List gif = Uint8List.fromList([
  ...ascii.encode('GIF89a'),
  ...List.filled(16, 0),
]);

/// A WebP header and filler.
final Uint8List webp = Uint8List.fromList([
  ...ascii.encode('RIFF'),
  ...[20, 0, 0, 0],
  ...ascii.encode('WEBPVP8 '),
  ...List.filled(12, 0),
]);

/// An SVG with a script in it.
final Uint8List svg = Uint8List.fromList(
  ascii.encode(
    '<svg xmlns="http://www.w3.org/2000/svg"><script>alert(1)</script></svg>',
  ),
);
