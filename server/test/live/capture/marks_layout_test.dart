/// Where arrows and labels go, in real chromium (script_mark.dart, kuhy
/// 2026-12-04: "lets not be sloppy").
///
/// Two marks just above and below the viewport's middle used to get arrows
/// from opposite sides that crossed; a label next to a button used to land on
/// the consent text above it. The overlay's own SVG is read back: arrows as
/// segments, labels as rectangles, the page's text as client rects.
@Tags(['live'])
library;

import 'dart:math';

import 'package:draft_studio_server/src/capture/aim.dart';
import 'package:draft_studio_server/src/capture/browser.dart';
import 'package:draft_studio_server/src/capture/marks.dart';
import 'package:draft_studio_server/src/capture/page.dart';
import 'package:draft_studio_server/src/capture/policy.dart' show Target;
import 'package:draft_studio_server/src/json.dart';
import 'package:test/test.dart';

import 'support.dart';

const _read = """
(() => {
  const svg = document.querySelector('[data-ds-overlay]'), num = (n, k) => +n.getAttribute(k);
  const box = (r) => [num(r, 'x'), num(r, 'y'), num(r, 'x') + num(r, 'width'), num(r, 'y') + num(r, 'height')];
  const text = [], range = document.createRange();
  const walk = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
  for (let n = walk.nextNode(); n; n = walk.nextNode()) {
    if (!n.data.trim()) continue;
    range.selectNodeContents(n);
    for (const r of range.getClientRects()) text.push([r.left, r.top, r.right, r.bottom]);
  }
  return {
    // tail to the arrowhead's point (a polygon's first point), the whole drawn arrow
    arrows: [...svg.querySelectorAll('line')].map((l, i) => [num(l, 'x1'), num(l, 'y1'),
      ...svg.querySelectorAll('polygon')[i].getAttribute('points').split(' ')[0].split(',').map(Number)]),
    labels: [...svg.querySelectorAll('rect')].filter((r) => r.getAttribute('fill') !== 'none').map(box),
    outlines: [...svg.querySelectorAll('rect')].filter((r) => r.getAttribute('fill') === 'none').map(box),
    text,
  };
})()""";

typedef _Point = (double, double);

bool _crosses(List<double> a, List<double> b) {
  double side(_Point u, _Point v, _Point w) =>
      (v.$1 - u.$1) * (w.$2 - u.$2) - (v.$2 - u.$2) * (w.$1 - u.$1);

  final p = (a[0], a[1]);
  final q = (a[2], a[3]);
  final r = (b[0], b[1]);
  final s = (b[2], b[3]);
  return side(p, q, r) * side(p, q, s) < 0 && side(r, s, p) * side(r, s, q) < 0;
}

// The least distance between two segments that do not cross (an end to the
// other segment).
double _apart(List<double> a, List<double> b) {
  double gap(_Point p, _Point u, _Point v) {
    final vx = v.$1 - u.$1;
    final vy = v.$2 - u.$2;
    final length = vx * vx + vy * vy;
    final k =
        (((p.$1 - u.$1) * vx + (p.$2 - u.$2) * vy) / (length == 0 ? 1 : length))
            .clamp(0, 1);
    final dx = p.$1 - u.$1 - k * vx;
    final dy = p.$2 - u.$2 - k * vy;
    return sqrt(dx * dx + dy * dy);
  }

  final p = (a[0], a[1]);
  final q = (a[2], a[3]);
  final r = (b[0], b[1]);
  final s = (b[2], b[3]);
  return [gap(p, r, s), gap(q, r, s), gap(r, p, q), gap(s, p, q)].reduce(min);
}

double _overlap(List<double> a, List<double> b) =>
    max(0, min(a[2], b[2]) - max(a[0], b[0])).toDouble() *
    max(0, min(a[3], b[3]) - max(a[1], b[1]));

List<List<double>> _rows(Object? raw) => [
  for (final row in raw! as List)
    [for (final n in row as List) (n as num).toDouble()],
];

void main() {
  final site = useSite();

  /// The overlay drawn for [marks] (aim, label) on the page at [path].
  Future<Json> drawn(String path, List<(String, String)> marks) {
    final rig = newRig();
    final chromium = Chromium(
      rig.profile,
      binary: findChromium(),
      timeout: captureTimeout,
    );
    return chromium.open((opened) async {
      final page = opened as BrowserPage;
      await page.goto('${site().base}$path');
      final targets = <(Target, Mark)>[];
      for (final (at, label) in marks) {
        final aim = parseAim(at, 'at');
        targets.add(((await page.find(aim)).first, Mark(aim, label: label)));
      }
      expect(await page.mark(targets), isTrue);
      return (await page.js(_read))! as Json;
    });
  }

  test('two marks beside the middle get arrows that do not cross', () async {
    final out = await drawn('/marks/crossing.html', [
      ('an…@gmail.com', 'czy to Pani e-mail?'),
      ('Poproś o dostęp', 'tylko jeśli to nie Pani e-mail'),
    ]);
    final arrows = _rows(out['arrows']);
    final labels = _rows(out['labels']);
    expect((arrows.length, labels.length), (2, 2));
    // Heads meeting at one point read as a cross.
    expect(_crosses(arrows[0], arrows[1]), isFalse);
    expect(_apart(arrows[0], arrows[1]), greaterThanOrEqualTo(20));
    expect(_overlap(labels[0], labels[1]), 0);
    // No label on either outline.
    for (final label in labels) {
      for (final outline in _rows(out['outlines'])) {
        expect(_overlap(label, outline), 0);
      }
    }
  });

  test('a label by a button keeps off the text around it', () async {
    final out = await drawn('/marks/dense.html', [
      ('Sprawdź przed wysłaniem', 'na końcu kliknąć'),
    ]);
    final label = _rows(out['labels']).single;
    final text = _rows(out['text']);
    expect(text.fold<double>(0, (sum, t) => sum + _overlap(label, t)), 0);
    expect(label[0] >= 0 && label[2] <= 1280, isTrue, reason: '$label');
    expect(label[1] >= 0 && label[3] <= 800, isTrue, reason: '$label');
  });

  test('a lone mark with room keeps the old arrow', () async {
    final out = await drawn('/marks/profile.html', [('Edytuj profil', '1')]);
    final [x1, y1, x2, y2] = _rows(out['arrows']).single;
    final label = _rows(out['labels']).single;
    // From right-below the box, towards the viewport's middle.
    expect(x1 > x2 && y1 > y2, isTrue);
    // The label hangs off the tail.
    expect(label[0], closeTo(x1, 0.001));
    expect(label[1], closeTo(y1, 0.001));
  });
}
