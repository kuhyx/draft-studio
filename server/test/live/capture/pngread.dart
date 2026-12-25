/// Decodes chromium's screenshots (8-bit RGB/RGBA, non-interlaced PNG).
library;

import 'dart:io';
import 'dart:typed_data';

/// PNG's Paeth predictor over the left, upper and upper-left bytes.
int paeth(int a, int b, int c) {
  final p = a + b - c;
  final pa = (p - a).abs();
  final pb = (p - b).abs();
  final pc = (p - c).abs();
  if (pa <= pb && pa <= pc) return a;
  return pb <= pc ? b : c;
}

/// One decoded image: pixels are the rows without their filter bytes.
typedef Image = ({int width, int height, int bpp, Uint8List pixels});

/// Reads [data]; fails on anything chromium does not write.
Image decode(List<int> data) {
  final bytes = Uint8List.fromList(data);
  if (String.fromCharCodes(bytes, 1, 4) != 'PNG') {
    throw const FormatException('not a PNG');
  }
  final view = ByteData.sublistView(bytes);
  final idat = BytesBuilder();
  var width = 0;
  var height = 0;
  var bpp = 0;
  for (var pos = 8; pos < bytes.length;) {
    final n = view.getUint32(pos);
    final kind = String.fromCharCodes(bytes, pos + 4, pos + 8);
    final body = pos + 8;
    if (kind == 'IHDR') {
      width = view.getUint32(body);
      height = view.getUint32(body + 4);
      final depth = bytes[body + 8];
      final color = bytes[body + 9];
      final interlace = bytes[body + 12];
      if (depth != 8 || interlace != 0 || (color != 2 && color != 6)) {
        throw FormatException('unexpected PNG: $depth $color $interlace');
      }
      bpp = color == 2 ? 3 : 4;
    } else if (kind == 'IDAT') {
      idat.add(Uint8List.sublistView(bytes, body, body + n));
    }
    pos += 12 + n;
  }
  final raw = zlib.decode(idat.takeBytes());
  final stride = width * bpp;
  final pixels = Uint8List(stride * height);
  for (var row = 0; row < height; row++) {
    final start = row * (stride + 1);
    final kind = raw[start];
    for (var i = 0; i < stride; i++) {
      final at = row * stride + i;
      final a = i >= bpp ? pixels[at - bpp] : 0;
      final b = row > 0 ? pixels[at - stride] : 0;
      final c = row > 0 && i >= bpp ? pixels[at - stride - bpp] : 0;
      final predicted = switch (kind) {
        0 => 0,
        1 => a,
        2 => b,
        3 => (a + b) ~/ 2,
        _ => paeth(a, b, c),
      };
      pixels[at] = (raw[start + 1 + i] + predicted) & 0xFF;
    }
  }
  return (width: width, height: height, bpp: bpp, pixels: pixels);
}

({int width, int height, int hits}) _count(
  List<int> data,
  bool Function(int r, int g, int b) hit,
) {
  final image = decode(data);
  final pixels = image.pixels;
  var hits = 0;
  for (var i = 0; i < pixels.length; i += image.bpp) {
    if (hit(pixels[i], pixels[i + 1], pixels[i + 2])) hits++;
  }
  return (width: image.width, height: image.height, hits: hits);
}

/// Size and count of pure-ish red pixels (r > 200, g < 60, b < 60).
(int, int, int) redPixels(List<int> data) {
  final found = _count(data, (r, g, b) => r > 200 && g < 60 && b < 60);
  return (found.width, found.height, found.hits);
}

/// Share of pixels in the new-tab test page's green (rgb(20, 140, 60), give
/// or take).
double greenShare(List<int> data) {
  final found = _count(
    data,
    (r, g, b) => r < 50 && g > 120 && g < 160 && b < 90,
  );
  return found.hits / (found.width * found.height);
}
