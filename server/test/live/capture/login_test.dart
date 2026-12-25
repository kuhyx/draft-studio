/// The login window on real chromium (headless here: never kuhy's display)
/// against a site whose login cookie has no expiry. The window closes itself,
/// and the headless capture that follows is still logged in, although chromium
/// drops session cookies when it exits.
@Tags(['live'])
library;

import 'dart:io';

import 'package:draft_studio_server/src/capture/cookiejar.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'login_window.dart';
import 'support.dart';
import 'walk_support.dart';

void main() {
  final site = useSite();

  Json spec() => {'url': '${site().base}/auth/home', 'name': 'acct'};

  Future<void> expectLoginRequired(Rig rig) async {
    final (_, body) = await capture(rig, spec());
    expect(body['error'], 'login-required');
  }

  Future<void> expectCaptured(Rig rig, [Json? also]) async {
    final (status, body) = await capture(rig, {...spec(), ...?also});
    expect(status, 200, reason: '$body');
  }

  test('the window closes itself and the session survives', () async {
    final rig = newRig();
    final (status, body) = await capture(rig, spec());
    expect((status, body['error']), (409, 'login-required'));
    final window = Window(site(), rig, settle: 0.5);
    await window.kuhy(submit);
    expect(await window.finished(), 'logged-in'); // nobody closed it
    expect(site().count('POST /auth/login'), greaterThanOrEqualTo(1));
    final jar = File(p.join(rig.profile, jarFile));
    expect(jar.statSync().mode & 0x1ff, 0x180); // 0600
    await expectCaptured(rig); // a new headless browser, still logged in
    // Control: the cookie has no expiry, so without the jar chromium forgot it.
    jar.deleteSync();
    await expectLoginRequired(rig);
  });

  test('closing the window by hand keeps the login', () async {
    final rig = newRig();
    final window = Window(site(), rig, settle: 600); // never decides itself
    await window.kuhy(submit);
    final jar = File(p.join(rig.profile, jarFile));
    final waited = Stopwatch()..start();
    while (!(jar.existsSync() && jar.readAsStringSync().contains('sid'))) {
      expect(waited.elapsed.inSeconds, lessThan(20), reason: 'never saved');
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    await window.closeByHand();
    expect(await window.finished(), 'closed');
    await expectCaptured(rig);
  });

  test('a login that never happens ends at the timeout', () async {
    final rig = newRig();
    final window = Window(site(), rig, timeout: 3);
    expect(await window.finished(), 'timeout');
    await expectLoginRequired(rig);
    await expectLoginRequired(rig); // profile free again
  });

  test('a single-page panel closes the window without a load', () async {
    final rig = newRig();
    // Opened on the origin, which redirects itself.
    final window = Window(site(), rig, path: '/spa/', settle: 0.5, unseen: 3);
    // A fast login: the form may be gone before a poll sees it.
    await window.kuhy(spaSubmit);
    expect(await window.finished(), 'logged-in');
    expect(site().count('POST /spa/api/login'), greaterThanOrEqualTo(1));
    // localStorage outlives the window.
    await expectCaptured(rig, {
      'url': '${site().base}/spa/dashboard',
      'name': 'spa',
    });
  });

  test('a window on a still logged-in site closes by itself', () async {
    final rig = newRig();
    final first = Window(site(), rig, path: '/spa/', settle: 0.5, unseen: 3);
    await first.kuhy(spaSubmit);
    expect(await first.finished(), 'logged-in');
    // A retry's window: the dashboard opens, no login page.
    final again = Window(site(), rig, path: '/spa/', unseen: 3);
    expect(await again.finished(), 'logged-in');
  });
}
