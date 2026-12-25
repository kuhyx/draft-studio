// BrowserPage and the network guard over a scripted fake CDP connection.
import 'dart:async';
import 'dart:convert';

import 'package:draft_studio_server/src/capture/aim.dart';
import 'package:draft_studio_server/src/capture/errors.dart';
import 'package:draft_studio_server/src/capture/guard.dart';
import 'package:draft_studio_server/src/capture/marks.dart';
import 'package:draft_studio_server/src/capture/page.dart';
import 'package:draft_studio_server/src/capture/policy.dart';
import 'package:draft_studio_server/src/capture/tabs.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:test/test.dart';

import '../support/capture_fakes.dart';

const field = Target(ref: 4, tag: 'input', text: 'Szukaj', field: true);

Json valued(Object? value) => {
  'result': <String, Object?>{'value': value},
};

/// Runtime.evaluate answers each page script with [of] the expression.
void evaluate(FakeCdp cdp, Object? Function(String expr) of) {
  Object answer(Json params) {
    final value = of(exprKey(params));
    return value is Exception ? value : valued(value);
  }

  cdp.answers['Runtime.evaluate'] = answer;
}

/// Answers from [script]; anything else is a loaded page.
void scripted(FakeCdp cdp, Map<String, Object?> script) => evaluate(
  cdp,
  (expr) => script.containsKey(expr) ? script[expr] : 'complete',
);

/// Runs [act] whenever an input event [method] is sent.
void onInput(
  FakeCdp cdp,
  String method,
  FutureOr<void> Function(Json params) act,
) {
  Object answer(Json params) {
    unawaited(Future.sync(() => act(params)));
    return <String, Object?>{};
  }

  cdp.answers[method] = answer;
}

BrowserPage readyPage(
  FakeCdp cdp, {
  Duration stepTimeout = const Duration(seconds: 10),
}) {
  scripted(cdp, {});
  final tabs = Tabs(cdp)
    ..attached('t1', 's1')
    ..target = 't1'
    ..session = 's1';
  return BrowserPage(
    cdp,
    tabs,
    Guard(cdp, cdp.clock),
    cdp.clock,
    stepTimeout: stepTimeout,
  );
}

List<String> evaluated(FakeCdp cdp) => [
  for (final [m, _, p] in cdp.sent)
    if (m == 'Runtime.evaluate') exprKey(p! as Json),
];

List<Object?> params(FakeCdp cdp, String method) => [
  for (final [m, _, p] in cdp.sent)
    if (m == method) p,
];

void main() {
  test('goto waits for the load and names navigation errors', () async {
    final cdp = FakeCdp();
    final page = readyPage(cdp);
    final states = <Object>[ChromiumFailed('context destroyed'), 'loading'];
    evaluate(cdp, (_) => states.isEmpty ? 'complete' : states.removeAt(0));
    await page.goto('http://x/');
    expect(states, isEmpty);
    expect(
      cdp.sent,
      contains(
        equals([
          'Page.navigate',
          's1',
          <String, Object?>{'url': 'http://x/'},
        ]),
      ),
    );
    cdp.answers['Page.navigate'] = <String, Object?>{
      'errorText': 'net::ERR_CONNECTION_REFUSED',
    };
    await expectLater(
      page.goto('http://x/'),
      throwsA(
        isA<ChromiumFailed>().having(
          (e) => '${e.extra}',
          'detail',
          contains('ERR_CONNECTION_REFUSED'),
        ),
      ),
    );
  });

  test('a page that never loads is given up at the step timeout', () async {
    final cdp = FakeCdp();
    final page = readyPage(cdp, stepTimeout: const Duration(seconds: 1));
    cdp.answers['Runtime.evaluate'] = valued('loading');
    // It still gets its screenshot.
    await page.goto('http://x/');
    expect(cdp.now, greaterThanOrEqualTo(1));
  });

  test('page script exceptions are named, and cut short', () async {
    final cdp = FakeCdp();
    final page = readyPage(cdp);
    cdp.answers['Runtime.evaluate'] = <String, Object?>{
      'exceptionDetails': <String, Object?>{'text': 'boom${'x' * 400}'},
    };
    await expectLater(
      page.url(),
      throwsA(
        isA<ChromiumFailed>().having(
          (e) => '${e.extra['detail']}',
          'detail',
          allOf(contains('boom'), hasLength('page script: '.length + 300)),
        ),
      ),
    );
    cdp.answers['Runtime.evaluate'] = <String, Object?>{
      'exceptionDetails': <String, Object?>{'text': 'boom'},
    };
    await expectLater(page.url(), throwsA(isA<ChromiumFailed>()));
  });

  test('reads, find, wait, highlight, mark, clear and shot', () async {
    final cdp = FakeCdp();
    final page = readyPage(cdp);
    final values = <String, Object?>{
      'location.href': 'http://x/a',
      '__ds.hasPassword()': true,
      '__ds.aim(${jsonEncode(const Aim(text: 'Domeny').js())})': <Object?>[
        <String, Object?>{'ref': 3, 'tag': 'a', 'text': 'Domeny'},
      ],
      '__ds.anchors("Twoje dane")': 2,
      '__ds.around(3)': 'twoje usługi domeny',
      '__ds.seen("Lista")': true,
      '__ds.highlight(3)': 1,
      '__ds.labels()': <Object?>['Domeny'],
    };
    evaluate(cdp, (expr) => values[expr]);
    cdp.answers['Page.captureScreenshot'] = <String, Object?>{
      'data': base64Encode([0x89, 0x50]),
    };
    expect(await page.url(), 'http://x/a');
    expect(await page.hasPassword(), isTrue);
    final found = await page.find(const Aim(text: 'Domeny'));
    expect(
      [for (final t in found) (t.ref, t.tag, t.text)],
      [(3, 'a', 'Domeny')],
    );
    expect(await page.anchors('Twoje dane'), 2);
    expect(await page.around(const [Target(ref: 3, tag: 'a')]), [
      'twoje usługi domeny',
    ]);
    expect(await page.waitFor('Lista'), isTrue);
    expect(await page.labels(), ['Domeny']);
    const target = Target(ref: 3, tag: 'a');
    expect(await page.highlight(target), isTrue);
    // Nothing answered: the element is gone.
    expect(
      await page.mark([(target, const Mark(Aim(text: 'x'), label: '1'))]),
      isFalse,
    );
    expect(evaluated(cdp).last, contains('__ds.mark([{"ref":3,"label":"1"'));
    await page.clear();
    expect(await page.screenshot(), [0x89, 0x50]);
    values['__ds.seen("Lista")'] = false;
    expect(await page.waitFor('Lista'), isFalse);
    // What the page calls truthy.
    for (final (value, yes) in <(Object?, bool)>[
      (0, false),
      ('', false),
      (<Object?>[], false),
      (<String, Object?>{}, false),
      (<Object?>[1], true),
      (<String, Object?>{'a': 1}, true),
    ]) {
      values['__ds.seen("Lista")'] = value;
      expect(await page.seen('Lista'), yes, reason: '$value');
    }
    // No list, no labels.
    values['__ds.labels()'] = null;
    expect(await page.labels(), isEmpty);
  });

  test('emulate and fresh tabs go through the open tabs', () async {
    final cdp = FakeCdp();
    final page = readyPage(cdp);
    await page.emulate('phone');
    final metrics =
        params(cdp, 'Emulation.setDeviceMetricsOverride').single! as Json;
    expect(metrics['mobile'], isTrue);
    cdp.answers['Target.createBrowserContext'] = <String, Object?>{
      'browserContextId': 'c1',
    };
    cdp.answers['Target.createTarget'] = <String, Object?>{'targetId': 'f1'};
    cdp.onPump.add(() => page.tabs.attached('f1', 'fs'));
    expect(await page.fresh(() async => page.session), 'fs');
    expect(page.session, 's1');
    expect(page.announced(), isEmpty);
  });

  test('a click reports blocked requests and submits', () async {
    final cdp = FakeCdp();
    final page = readyPage(cdp);
    scripted(cdp, {
      '__ds.point(1)': <String, Object?>{'x': 10, 'y': 20, 'hit': true},
      '__ds.takeSubmits()': <Object?>['http://x/f'],
    });
    onInput(cdp, 'Input.dispatchMouseEvent', (p) {
      if (p['type'] == 'mousePressed') {
        page.guard.handle(paused('POST', 'http://x/api', rid: 'r9'));
      }
    });
    final blocked = await page.click(
      const Target(ref: 1, tag: 'button'),
      allowSubmit: true,
      allowed: [],
    );
    expect(blocked, [('POST', 'http://x/api'), (submit, 'http://x/f')]);
    expect(
      [
        for (final p in params(cdp, 'Input.dispatchMouseEvent'))
          (p! as Json)['type'],
      ],
      ['mouseMoved', 'mousePressed', 'mouseReleased'],
    );
    final exprs = evaluated(cdp);
    expect(exprs, contains('__ds.allow = true'));
    expect(exprs.last, '__ds.allow = false');
  });

  test('a click waits for a write paused after the quiet period', () async {
    // Seen under -n 4 at a 10 % CPU cap: chromium announced the click's POST
    // at once but paused it 631 ms later, after the 0.5 s quiet period, so the
    // capture reported success (200).
    final cdp = FakeCdp();
    final page = readyPage(cdp);
    const url = 'http://x/api/save';
    scripted(cdp, {
      '__ds.point(1)': <String, Object?>{'x': 10, 'y': 20, 'hit': true},
      '__ds.takeSubmits()': <Object?>[],
    });
    onInput(cdp, 'Input.dispatchMouseEvent', (p) async {
      if (p['type'] == 'mouseReleased') {
        await cdp.handlers['Network.requestWillBeSent']!(
          willSend('POST', url, 'n1'),
        );
      }
    });
    cdp.onPump.addAll([
      for (var i = 0; i < 7; i++) () {},
      () => cdp.handlers['Fetch.requestPaused']!(
        paused('POST', url, network: 'n1'),
      ),
    ]);
    final blocked = await page.click(
      const Target(ref: 1, tag: 'button'),
      allowSubmit: false,
      allowed: [],
    );
    expect(blocked, [('POST', url)]);
    // It waited for the pause, not for a clock.
    expect(cdp.now, greaterThan(0.5));
    expect(cdp.onPump, isEmpty);
  });

  for (final point in <Object?>[
    null,
    <String, Object?>{'x': 1, 'y': 1, 'hit': false},
  ]) {
    test('a click refuses a covered or vanished target: $point', () async {
      final cdp = FakeCdp();
      final page = readyPage(cdp);
      cdp.answers['Runtime.evaluate'] = valued(point);
      await expectLater(
        page.click(
          const Target(ref: 1, tag: 'a', text: 'Domeny'),
          allowSubmit: false,
          allowed: [],
        ),
        throwsA(
          isA<Covered>().having((e) => e.extra, 'extra', {'text': 'Domeny'}),
        ),
      );
      expect(cdp.methods(), isNot(contains('Input.dispatchMouseEvent')));
    });
  }

  test('leavesLogin polls until the client-side redirect happens', () async {
    final cdp = FakeCdp();
    final page = readyPage(cdp);
    // The SPA's redirect lands on the fourth look.
    var asked = 3;
    evaluate(
      cdp,
      (expr) => switch (expr) {
        'location.href' =>
          asked-- > 0 ? 'http://x/security/login' : 'http://x/dashboard',
        '__ds.hasPassword()' => false,
        _ => 'complete',
      },
    );
    expect(await page.leavesLogin(const Duration(seconds: 5)), isTrue);
    // Event-driven: it returned as soon as the page moved on.
    expect(cdp.now, allOf(greaterThan(0.2), lessThan(1)));
  });

  test('leavesLogin gives up at the window, past a navigation', () async {
    final cdp = FakeCdp();
    final page = readyPage(cdp);
    var looks = 0;
    evaluate(cdp, (expr) {
      if (expr != 'location.href') return false;
      // The first look: mid-navigation.
      if (looks++ == 0) return ChromiumFailed('context destroyed');
      return 'http://x/security/login';
    });
    expect(await page.leavesLogin(const Duration(seconds: 2)), isFalse);
    expect(cdp.now, greaterThanOrEqualTo(2));
  });

  test('type focuses, inserts text and reports what it sent', () async {
    final cdp = FakeCdp();
    final page = readyPage(cdp);
    scripted(cdp, {
      '__ds.focus(4)': true,
      '__ds.takeSubmits()': <Object?>['http://x/f'],
    });
    onInput(
      cdp,
      'Input.insertText',
      (_) => page.guard.handle(paused('POST', 'http://x/api', rid: 'r9')),
    );
    final blocked = await page.type(field, 'kuhy', allowed: []);
    expect(blocked, [('POST', 'http://x/api'), (submit, 'http://x/f')]);
    expect(params(cdp, 'Input.insertText'), [
      <String, Object?>{'text': 'kuhy'},
    ]);
    // Typing never submits.
    expect(evaluated(cdp), contains('__ds.allow = false'));
    expect(evaluated(cdp), isNot(contains('__ds.allow = true')));
  });

  test('type refuses a field it cannot focus', () async {
    final cdp = FakeCdp();
    final page = readyPage(cdp);
    cdp.answers['Runtime.evaluate'] = valued(false);
    await expectLater(
      page.type(field, 'kuhy', allowed: []),
      throwsA(isA<Covered>()),
    );
    expect(cdp.methods(), isNot(contains('Input.insertText')));
  });
}
