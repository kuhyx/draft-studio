// openPage and arm over a scripted fake CDP: every target guarded before it
// runs, or the capture fails.
import 'package:draft_studio_server/src/capture/arm.dart';
import 'package:draft_studio_server/src/capture/errors.dart';
import 'package:draft_studio_server/src/capture/page.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:test/test.dart';

import '../support/capture_fakes.dart';

const armedCalls = [
  'Network.enable',
  'Network.setBypassServiceWorker',
  'Fetch.enable',
  'Runtime.runIfWaitingForDebugger',
];

final notFound = ChromiumFailed("Fetch.enable: 'Fetch.enable' wasn't found");

/// A Target.attachedToTarget event; [parent] is the session it attached under
/// (null: the browser).
Future<void> attach(
  FakeCdp cdp,
  String session,
  String target,
  String kind, {
  String? parent,
}) async => await cdp.handlers['Target.attachedToTarget']!(<String, Object?>{
  'params': <String, Object?>{
    'sessionId': session,
    'targetInfo': <String, Object?>{'targetId': target, 'type': kind},
  },
  'sessionId': ?parent,
});

void detach(FakeCdp cdp, String session) =>
    cdp.handlers['Target.detachedFromTarget']!(<String, Object?>{
      'params': <String, Object?>{'sessionId': session},
    });

/// openPage whose tab t1 attaches as session "main".
Future<BrowserPage> opened(FakeCdp cdp) {
  cdp.answers.putIfAbsent(
    'Target.createTarget',
    () => <String, Object?>{'targetId': 't1'},
  );
  cdp.onPump.add(() => attach(cdp, 'main', 't1', 'page'));
  return openPage(cdp, cdp.clock);
}

/// What arming sent to [session] (a page tab's device, device.dart, is checked
/// on its own).
List<String> on(FakeCdp cdp, String session) => [
  for (final [m, s, _] in cdp.sent)
    if (s == session && !(m! as String).startsWith('Emulation.')) m as String,
];

void main() {
  test('openPage sets up interception everywhere', () async {
    final cdp = FakeCdp();
    cdp.onPump.add(() => attach(cdp, 'other', 't0', 'service_worker'));
    final page = await opened(cdp);
    expect(page.session, 'main');
    expect(page.tabs.target, 't1');
    expect(page.tabs.pages, {'t1': 'main'});
    expect(on(cdp, 'other'), armedCalls);
    final main = on(cdp, 'main');
    expect(main.take(3), armedCalls.take(3));
    expect(main, contains('Page.addScriptToEvaluateOnNewDocument'));
    final sent = [
      for (final [m, s, _] in cdp.sent)
        if (s == 'main') m,
    ];
    // Before it runs, and when followed.
    expect(sent.first, 'Emulation.setDeviceMetricsOverride');
    expect(sent.last, 'Emulation.setDeviceMetricsOverride');
    final metrics =
        cdp.sent.firstWhere(
              (e) => e[0] == 'Emulation.setDeviceMetricsOverride',
            )[2]!
            as Json;
    expect(
      (metrics['width'], metrics['height'], metrics['deviceScaleFactor']),
      (1280, 800, 2),
    );
    expect(cdp.handlers, contains('Fetch.requestPaused'));
    // A tab that closed itself is never followed or closed again.
    detach(cdp, 'main');
    expect(page.tabs.pages, isEmpty);
  });

  test('a dedicated worker under an armed frame uses its guard', () async {
    final cdp = FakeCdp();
    final page = await opened(cdp);
    // What chromium answers on a "worker" session.
    cdp.answers['Fetch.enable'] = notFound;
    await attach(cdp, 'w1', 'tw1', 'worker', parent: 'main');
    cdp.answers.remove('Fetch.enable');
    // An iframe is armed like a page, and its workers ride on its guard.
    await attach(cdp, 'f2', 'tf2', 'iframe', parent: 'main');
    cdp.answers['Fetch.enable'] = notFound;
    await attach(cdp, 'w2', 'tw2', 'worker', parent: 'f2');
    const bare = ['Network.enable', 'Runtime.runIfWaitingForDebugger'];
    expect(on(cdp, 'w1'), bare);
    expect(on(cdp, 'w2'), bare);
    expect(page.tabs.pages, {'t1': 'main'});
  });

  test('a worker outside an armed frame must enable Fetch itself', () async {
    final cdp = FakeCdp();
    await opened(cdp);
    // Under the browser connection: no frame covers it.
    await attach(cdp, 'w1', 'tw1', 'worker');
    expect(on(cdp, 'w1'), armedCalls);
    detach(cdp, 'main');
    cdp.answers['Fetch.enable'] = notFound;
    // Its frame went away.
    await expectLater(
      attach(cdp, 'w2', 'tw2', 'worker', parent: 'main'),
      throwsA(
        isA<Unguarded>()
            .having((e) => e.code, 'code', 'unguarded-target')
            .having((e) => e.extra['kind'], 'kind', 'worker'),
      ),
    );
    // It stays paused.
    expect(on(cdp, 'w2'), isNot(contains('Runtime.runIfWaitingForDebugger')));
  });

  for (final kind in const [
    'page',
    'iframe',
    'shared_worker',
    'service_worker',
    'auction_worklet',
  ]) {
    test('a $kind without Fetch fails closed and is never driven', () async {
      final cdp = FakeCdp();
      final page = await opened(cdp);
      cdp.answers['Fetch.enable'] = notFound;
      await expectLater(
        attach(cdp, 'x', 'tx', kind, parent: 'main'),
        throwsA(
          isA<Unguarded>().having((e) => e.status, 'status', 502).having(
            (e) => e.extra,
            'extra',
            {
              'kind': kind,
              'detail': "Fetch.enable: 'Fetch.enable' wasn't found",
            },
          ),
        ),
      );
      // An unguarded popup is never followed or shot.
      expect(page.tabs.pages, {'t1': 'main'});
      expect(on(cdp, 'x'), armedCalls.take(3));
    });
  }
}
