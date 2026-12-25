// The fresh (logged-out) tab: its own browser context, armed before use, the
// session tab kept.
import 'package:draft_studio_server/src/capture/errors.dart';
import 'package:draft_studio_server/src/capture/fresh.dart';
import 'package:draft_studio_server/src/capture/guard.dart';
import 'package:draft_studio_server/src/capture/page.dart';
import 'package:draft_studio_server/src/capture/tabs.dart';
import 'package:test/test.dart';

import '../support/capture_fakes.dart';

Future<(FakeCdp, Tabs)> session() async {
  final cdp = FakeCdp();
  final tabs = Tabs(cdp)..attached('main', 's-main');
  await tabs.follow('main');
  cdp.answers['Target.createBrowserContext'] = <String, Object?>{
    'browserContextId': 'ctx',
  };
  cdp.answers['Target.createTarget'] = <String, Object?>{'targetId': 'fresh'};
  // The attach handler armed it.
  cdp.onPump.add(() => tabs.attached('fresh', 's-fresh'));
  return (cdp, tabs);
}

void main() {
  test('drives a new context tab, then closes it and goes back', () async {
    final (cdp, tabs) = await session();
    await freshTab(cdp, tabs, () async {
      expect(tabs.target, 'fresh');
      expect(tabs.session, 's-fresh');
      // What a goto in the fresh tab does: the session tab stays.
      await tabs.closeOthers();
      expect(tabs.pages, contains('main'));
    });
    expect(tabs.target, 'main');
    expect(tabs.pages, isNot(contains('fresh')));
    expect(
      cdp.sent,
      containsAll([
        equals([
          'Target.createTarget',
          null,
          <String, Object?>{'url': 'about:blank', 'browserContextId': 'ctx'},
        ]),
        equals([
          'Target.closeTarget',
          null,
          <String, Object?>{'targetId': 'fresh'},
        ]),
      ]),
    );
    expect(cdp.methods().last, 'Target.disposeBrowserContext');
    expect(tabs.keep, isEmpty);
  });

  test(
    'a failure inside still restores, disposal errors are ignored',
    () async {
      final (cdp, tabs) = await session();
      cdp.answers['Target.disposeBrowserContext'] = ChromiumFailed('gone');
      await expectLater(
        freshTab<void>(cdp, tabs, () async => throw NoTarget(0, 'x', [])),
        throwsA(isA<NoTarget>()),
      );
      expect(tabs.target, 'main');
    },
  );

  test('the session tab closing meanwhile fails the capture', () async {
    final (cdp, tabs) = await session();
    await expectLater(
      freshTab(cdp, tabs, () async => tabs.detached('s-main')),
      throwsA(
        isA<ChromiumFailed>().having(
          (e) => '$e',
          'message',
          contains('session tab'),
        ),
      ),
    );
  });

  test('a page goes fresh through its tabs', () async {
    final (cdp, tabs) = await session();
    final page = BrowserPage(cdp, tabs, Guard(cdp, cdp.clock), cdp.clock);
    await page.fresh(() async => expect(page.session, 's-fresh'));
    expect(page.session, 's-main');
  });
}
