/// What the canvas shows, read from a screenshot: pictures and letters of the
/// draft are paint, no element of the page holds them.
library;

import 'dart:convert';
import 'dart:math' as math;

import '../capture/pngread.dart' as png;
import 'env.dart';

/// A place in the window, in its pixels.
typedef Box = ({double x, double y, double w, double h});

/// A colour as red, green, blue.
typedef Rgb = (int, int, int);

/// One look at the window.
class Shot {
  /// Wraps the decoded screenshot.
  const new(this._image);

  final png.Image _image;

  /// The colour at a point.
  Rgb at(int x, int y) {
    final i = (y * _image.width + x) * _image.bpp;
    final pixels = _image.pixels;
    return (pixels[i], pixels[i + 1], pixels[i + 2]);
  }

  static int _apart(Rgb a, Rgb b) => [
    (a.$1 - b.$1).abs(),
    (a.$2 - b.$2).abs(),
    (a.$3 - b.$3).abs(),
  ].reduce(math.max);

  ({int l, int t, int r, int b}) _edges(Box? box) => (
    l: math.max(0, box?.x.ceil() ?? 0),
    t: math.max(0, box?.y.ceil() ?? 0),
    r: math.min(
      _image.width,
      box == null ? _image.width : (box.x + box.w).floor(),
    ),
    b: math.min(
      _image.height,
      box == null ? _image.height : (box.y + box.h).floor(),
    ),
  );

  /// The place that the pixels of [color] fill inside [inside], and their
  /// count; null when there are none.
  ({Box box, int count})? painted(Rgb color, {Box? inside, int slack = 6}) {
    final (:l, :t, :r, :b) = _edges(inside);
    var (left, top, right, bottom, count) = (r, b, l, t, 0);
    for (var y = t; y < b; y++) {
      for (var x = l; x < r; x++) {
        if (_apart(at(x, y), color) > slack) continue;
        count++;
        left = math.min(left, x);
        right = math.max(right, x + 1);
        top = math.min(top, y);
        bottom = math.max(bottom, y + 1);
      }
    }
    if (count == 0) return null;
    return (
      box: (
        x: left.toDouble(),
        y: top.toDouble(),
        w: (right - left).toDouble(),
        h: (bottom - top).toDouble(),
      ),
      count: count,
    );
  }

  /// The colour most of [inside] has.
  Rgb ground(Box inside) {
    final (:l, :t, :r, :b) = _edges(inside);
    final seen = <Rgb, int>{};
    for (var y = t; y < b; y += 3) {
      for (var x = l; x < r; x += 3) {
        seen.update(at(x, y), (n) => n + 1, ifAbsent: () => 1);
      }
    }
    return seen.entries.reduce((a, b) => b.value > a.value ? b : a).key;
  }

  /// The words of the line of letters [line]: its stretches of columns with
  /// ink, a gap of up to [gap] pixels being one between letters.
  List<Box> words(Box line, {int gap = 3, int slack = 60}) {
    final (:l, :t, :r, :b) = _edges(line);
    final below = ground(line);
    final found = <Box>[];
    int? from;
    var to = l;
    void end() {
      if (from case final x?) {
        found.add((
          x: x.toDouble(),
          y: line.y,
          w: (to - x).toDouble(),
          h: line.h,
        ));
      }
      from = null;
    }

    for (var x = l; x < r; x++) {
      if (![for (var y = t; y < b; y++) at(x, y)]
          .any((color) => _apart(color, below) > slack)) {
        continue;
      }
      if (x - to > gap) end();
      from ??= x;
      to = x + 1;
    }
    end();
    return found;
  }

  /// The lines of letters inside [inside], top to bottom: the stretches of
  /// rows that hold anything but the [ground].
  List<Box> lines(Box inside, {int slack = 60}) {
    final (:l, :t, :r, :b) = _edges(inside);
    final below = ground(inside);
    final found = <Box>[];
    int? top;
    var (left, right) = (r, l);
    for (var y = t; y <= b; y++) {
      var hasInk = false;
      for (var x = l; y < b && x < r; x++) {
        if (_apart(at(x, y), below) <= slack) continue;
        hasInk = true;
        left = math.min(left, x);
        right = math.max(right, x + 1);
      }
      if (hasInk) {
        top ??= y;
      } else if (top != null) {
        found.add((
          x: left.toDouble(),
          y: top.toDouble(),
          w: (right - left).toDouble(),
          h: (y - top).toDouble(),
        ));
        top = null;
        (left, right) = (r, l);
      }
    }
    return found;
  }
}

/// Looking at the paint.
extension Paint on Tab {
  /// The window as it is now.
  Future<Shot> look() async {
    final shot = await call('Page.captureScreenshot', {'format': 'png'});
    return Shot(png.decode(base64Decode(shot['data']! as String)));
  }

  /// Looks until [found] answers something; fails with [what].
  Future<T> seen<T extends Object>(
    T? Function(Shot shot) found, {
    required String what,
    int tries = 40,
  }) async {
    for (var i = 0; i < tries; i++) {
      if (found(await look()) case final it?) return it;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    await screenshot('unseen');
    throw StateError('not painted: $what');
  }
}

/// The place of a control.
Box boxOf(Node node) => (x: node.x, y: node.y, w: node.w, h: node.h);
