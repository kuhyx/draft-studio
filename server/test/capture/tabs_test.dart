// Tabs, and BrowserPage following the tab a click opens, over a scripted fake
// CDP connection.
import 'package:draft_studio_server/src/capture/guard.dart';
import 'package:draft_studio_server/src/capture/page.dart';
import 'package:draft_studio_server/src/capture/policy.dart';
import 'package:draft_studio_server/src/capture/tabs.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:test/test.dart';

import '../support/capture_fakes.dart';

const button = Target(ref: 1, tag: 'button', text: 'Otwórz');

/// Our tab t1/s1 plus chromium's start tab; `values[(session, expr)]` answers
/// page scripts, a function being asked each time.
Future<BrowserPage> tabPage(
  FakeCdp cdp,
  Map<(String, String), Object> values,
  void Function(BrowserPage page) onPress,
) async {
  final tabs = Tabs(cdp)
    ..attached('t0', 'blank')
    ..attached('t1', 's1')
    ..target = 't1'
    ..session = 's1';
  final page = BrowserPage(cdp, tabs, Guard(cdp, cdp.clock), cdp.clock);
  final defaults = <String, Object>{
    '__ds.point(1)': <String, Object?>{'x': 5, 'y': 5, 'hit': true},
    '__ds.takeSubmits()': <Object?>[],
  };
  Object evaluate(Json params) {
    final expr = exprKey(params);
    final on = cdp.sent.last[1]! as String;
    var value = values[(on, expr)] ?? defaults[expr] ?? 'complete';
    if (value is Object Function()) value = value();
    return <String, Object?>{
      'result': <String, Object?>{'value': value},
    };
  }

  Object dispatch(Json params) {
    if (params['type'] == 'mousePressed') onPress(page);
    return <String, Object?>{};
  }

  cdp.answers['Runtime.evaluate'] = evaluate;
  cdp.answers['Input.dispatchMouseEvent'] = dispatch;
  return page;
}

List<Object?> evaluated(FakeCdp cdp, String expr) => [
  for (final [m, s, p] in cdp.sent)
    if (m == 'Runtime.evaluate' && exprKey(p! as Json) == expr) s,
];

List<Object?> closed(FakeCdp cdp) => [
  for (final [m, _, p] in cdp.sent)
    if (m == 'Target.closeTarget') (p! as Json)['targetId'],
];

List<Object?> raise(String session) => [
  'Page.bringToFront',
  session,
  <String, Object?>{},
];

void main() {
  test('tabs follow the newest and forget closed ones', () async {
    final cdp = FakeCdp();
    final tabs = Tabs(cdp)
      ..attached('t0', 'blank')
      ..attached('t1', 's1');
    final before = tabs.pages.keys.toSet();
    expect(tabs.openedSince(before), isNull);
    tabs
      ..attached('t2', 's2')
      ..attached('t3', 's3');
    expect(tabs.openedSince(before), 't3');
    tabs
      ..detached('s3')
      ..detached('gone');
    expect(tabs.openedSince(before), 't2');
    await tabs.follow('t2');
    expect((tabs.target, tabs.session), ('t2', 's2'));
    final metrics =
        cdp.sent.firstWhere(
              (e) =>
                  e[0] == 'Emulation.setDeviceMetricsOverride' && e[1] == 's2',
            )[2]!
            as Json;
    expect(
      (metrics['width'], metrics['height'], metrics['deviceScaleFactor']),
      (1280, 800, 2),
    );
    expect(
      cdp.sent,
      contains(equals(['Page.enable', 's2', <String, Object?>{}])),
    );
    await tabs.closeOthers();
    expect(closed(cdp), ['t0', 't1']);
    expect(tabs.pages, {'t2': 's2'});
    expect(cdp.sent.last, raise('s2'));
    cdp.sent.clear();
    await tabs.closeOthers(); // nothing else open: nothing to close or raise
    expect(cdp.sent, isEmpty);
  });

  test('a clean click follows the newest tab it opened', () async {
    final cdp = FakeCdp();
    var loading = 2;
    final page = await tabPage(
      cdp,
      {
        ('s3', 'document.readyState'): () =>
            loading-- > 0 ? 'loading' : 'complete',
      },
      (page) => page.tabs
        ..attached('t2', 's2')
        ..attached('t3', 's3'),
    );
    expect(await page.click(button, allowSubmit: true, allowed: []), isEmpty);
    expect(page.session, 's3');
    expect(page.tabs.pages, {'t3': 's3'});
    // It waited for the new tab to load.
    expect(
      evaluated(cdp, 'document.readyState').where((s) => s == 's3'),
      hasLength(3),
    );
    expect(evaluated(cdp, '__ds.takeSubmits()'), ['s1', 's3']);
    expect(evaluated(cdp, '__ds.allow = false'), ['s1']);
    expect(closed(cdp), ['t0', 't1', 't2']);
    expect(cdp.sent.last, raise('s3'));
    expect([
      for (final [m, s, _] in cdp.sent) (m, s),
    ], contains(('Emulation.setDeviceMetricsOverride', 's3')));
    await page.url();
    expect(cdp.sent.last[1], 's3'); // later steps run on the followed tab
  });

  test('a refused click stays on the clicked tab', () async {
    final cdp = FakeCdp();
    final page = await tabPage(
      cdp,
      {
        ('s2', '__ds.takeSubmits()'): <Object?>['http://x/form'],
      },
      (page) {
        page.tabs.attached('t2', 's2');
        page.guard.handle(
          paused('POST', 'http://x/api/tab', rid: 'r7', session: 's2'),
        );
      },
    );
    final blocked = await page.click(button, allowSubmit: false, allowed: []);
    expect(blocked, [('POST', 'http://x/api/tab'), (submit, 'http://x/form')]);
    // The refusal's shot outlines the button.
    expect(page.session, 's1');
    expect(page.tabs.pages, {'t1': 's1'});
    expect(
      cdp.sent,
      contains(
        equals([
          'Target.closeTarget',
          null,
          <String, Object?>{'targetId': 't2'},
        ]),
      ),
    );
    expect(cdp.sent.last, raise('s1'));
  });

  test('a new tab that closes itself is not followed', () async {
    final cdp = FakeCdp();
    late BrowserPage page;
    page = await tabPage(cdp, {
      ('s2', 'document.readyState'): () {
        page.tabs.detached('s2');
        return 'loading';
      },
    }, (p) => p.tabs.attached('t2', 's2'));
    expect(await page.click(button, allowSubmit: false, allowed: []), isEmpty);
    // It stopped waiting once the tab went away.
    expect(
      evaluated(cdp, 'document.readyState').where((s) => s == 's2'),
      hasLength(1),
    );
    expect(page.session, 's1');
    expect(evaluated(cdp, '__ds.takeSubmits()'), ['s1']);
  });

  test('an opener that closes itself hands over to its new tab', () async {
    final cdp = FakeCdp();
    final page = await tabPage(
      cdp,
      {},
      (page) => page.tabs
        ..attached('t2', 's2')
        ..detached('s1'),
    );
    expect(await page.click(button, allowSubmit: true, allowed: []), isEmpty);
    expect(evaluated(cdp, 'document.readyState'), isNot(contains('s1')));
    expect(evaluated(cdp, '__ds.takeSubmits()'), ['s2']);
    expect(evaluated(cdp, '__ds.allow = false'), isEmpty);
    expect(page.session, 's2');
    expect(page.tabs.pages, {'t2': 's2'});
  });
}
