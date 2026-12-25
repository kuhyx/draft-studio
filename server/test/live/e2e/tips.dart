/// The probes of `tests/e2e/tips.py`. The bubble is paint, so it is read from
/// the body mark `data-tip` of app/lib/src/tips.dart.
library;

import 'dart:convert';

import 'editor.dart';
import 'env.dart';

/// The bubble: what it says, whether it holds a demo, and its rect.
typedef Bubble = ({
  String label,
  String text,
  bool demo,
  double l,
  double t,
  double r,
  double b,
  double vw,
  double vh,
});

/// The word of the tooltip [key] in [tag].
String tip(String key, [String tag = 'en']) =>
    (words(tag)['tips']! as Map<String, Object?>)[key]! as String;

/// The bubble lies wholly in the window.
bool inside(Bubble v) => v.l >= 0 && v.t >= 0 && v.r <= v.vw && v.b <= v.vh;

/// Reading the bubble.
extension Bubbles on Tab {
  /// Waits for a bubble (saying [text]), standing still.
  Future<Bubble> bubble([String? text, double timeout = 3]) async {
    final cond = text == null ? 'true' : 'v.text === ${jsonEncode(text)}';
    String? before;
    for (var i = 0; i < 20; i++) {
      final raw = await wait(
        '(() => { const s = document.body.dataset.tip; if (!s) return '
        'null; const v = JSON.parse(s); return $cond ? JSON.stringify('
        '{...v, vw: innerWidth, vh: innerHeight}) : null })()',
        timeout: timeout,
        what: 'bubble ${text ?? ''}',
      ) as String;
      if (raw == before) break;
      before = raw;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final v = jsonDecode(before!) as Map<String, Object?>;
    double at(String key) => (v[key]! as num).toDouble();
    return (
      label: v['label']! as String,
      text: v['text']! as String,
      demo: v['demo']! as bool,
      l: at('l'),
      t: at('t'),
      r: at('r'),
      b: at('b'),
      vw: at('vw'),
      vh: at('vh'),
    );
  }

  /// Waits until no bubble is left.
  Future<void> noBubble() =>
      wait('!document.body.dataset.tip', timeout: 3, what: 'bubble hidden');

  /// Whether the painted bubble [v] changes: the demo's loop, which the DOM
  /// does not know of. The mouse stays where it is.
  Future<bool> moving(Bubble v) async {
    final seen = <Object?>{};
    for (var i = 0; i < 4; i++) {
      final shot = await call('Page.captureScreenshot', {
        'clip': {
          'x': v.l,
          'y': v.t,
          'width': v.r - v.l,
          'height': v.b - v.t,
          'scale': 1,
        },
      });
      seen.add(shot['data']);
      await Future<void>.delayed(const Duration(milliseconds: 170));
    }
    return seen.length > 1;
  }

  /// The names of every control, as a screen reader gets them.
  Future<List<String>> names() async => [
    for (final node in await all()) node.name,
  ];
}

/// Selects [needle] of the tooltip sample and waits for the selection toolbar.
Future<void> toolbarOn(Env env, String needle) async {
  final at = tipText.indexOf(needle);
  await env.focusText();
  await env.b.select(at, at + needle.length);
  await env.b.find('#ask');
}

/// Selects a sentence part and has it rewritten, by mouse or by [tap].
Future<void> proposeSample(Env env, {bool tap = false}) async {
  await toolbarOn(env, 'alpha beta gamma');
  if (tap) {
    await env.b.touch('#rewrite');
  } else {
    await env.b.click('#rewrite');
  }
  await env.b.wait(
    "JSON.parse(document.body.dataset.hunks ?? '[]').length > 0",
    timeout: 15,
    what: 'diff shown',
  );
}
