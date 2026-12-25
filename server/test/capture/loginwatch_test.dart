/// The login window finishes by itself: a fake DevTools browser, a fake clock,
/// no real chromium.
library;

import 'dart:convert';

import 'package:draft_studio_server/src/capture/cdp.dart';
import 'package:draft_studio_server/src/capture/cookiejar.dart';
import 'package:draft_studio_server/src/capture/errors.dart' as errors;
import 'package:draft_studio_server/src/capture/loginwatch.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:test/test.dart';

import '../support/capture_fakes.dart';

const _origin = 'https://panel.example';
const _login = '$_origin/login';
const _home = '$_origin/home';
const _root = '$_origin/';

/// A scripted browser-level Cdp: [pages] maps target id to what its main frame
/// shows.
class _Browser extends Cdp {
  new() : super(NoWire(), deadline: 0);

  final Map<String, Json> pages = {};
  final List<String> calls = [];
  bool dead = false;
  bool closed = false;

  /// Replaces the value `Runtime.evaluate` returns.
  Object? value;

  /// Replaces the reply of `Target.attachToTarget`.
  Json? attach;

  void show(
    String url, {
    bool ready = true,
    bool password = false,
    String tid = 't1',
  }) => pages[tid] = {'url': url, 'ready': ready, 'password': password};

  @override
  int send(String method, {String? session, Json params = const {}}) {
    calls.add(method);
    if (dead) throw errors.ChromiumFailed('send: gone');
    closed = closed || method == 'Browser.close';
    return 1;
  }

  @override
  Future<Json> call(
    String method, {
    String? session,
    Json params = const {},
  }) async {
    calls.add(method);
    if (dead) throw errors.ChromiumFailed('devtools: eof');
    if (method == 'Target.getTargets') {
      return {
        'targetInfos': [
          {'targetId': 'w', 'type': 'service_worker', 'url': ''},
          for (final MapEntry(:key, :value) in pages.entries)
            {'targetId': key, 'type': 'page', 'url': value['url']},
        ],
      };
    }
    if (method == 'Target.attachToTarget') {
      return attach ?? {'sessionId': 's-${params['targetId']}'};
    }
    final page = pages[session!.substring(2)]!;
    if (page['broken'] == true) {
      throw errors.ChromiumFailed('Runtime.evaluate: no context');
    }
    return {
      'result': {'value': value ?? jsonEncode(page)},
    };
  }
}

class _Jar implements CookieJar {
  int saves = 0;
  bool dead = false;

  @override
  Future<void> save(Cdp cdp) async {
    if (dead) throw errors.ChromiumFailed('jar: gone');
    saves++;
  }

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Time moves only when the watcher sleeps; `script[n]` runs before the n-th
/// poll.
class _Rig {
  new({double timeout = 600, bool seenLogin = false}) {
    watch = LoginWatch(
      browser,
      _origin,
      jar,
      clock: () => now,
      sleep: sleep,
      alive: () => !browser.closed,
      timeout: timeout,
      seenLogin: seenLogin,
    );
  }

  double now = 0;
  final _Browser browser = _Browser();
  final _Jar jar = _Jar();
  final Map<int, void Function()> script = {};
  int polls = 0;
  late final LoginWatch watch;

  Future<void> sleep(Duration time) async {
    polls++;
    now += time.inMicroseconds / Duration.microsecondsPerSecond;
    script[polls]?.call();
  }
}

void main() {
  test('leaving the login page closes the window by itself', () async {
    final rig = _Rig();
    rig.browser.show(_login, password: true);
    rig.script[4] = () => rig.browser.show(_home);
    expect(await rig.watch.run(), 'logged-in');
    expect(rig.browser.closed, isTrue);
    expect(rig.jar.saves, greaterThanOrEqualTo(1));
    expect(rig.now, lessThan(10));
  });

  test('a page that has not settled does not close the window', () async {
    final rig = _Rig();
    rig.browser.show(_login, password: true);
    rig.script[2] = () => rig.browser.show(_home);
    // 1 s on the dashboard, then login again.
    rig.script[4] = () => rig.browser.show(_login, password: true);
    rig.script[8] = () => rig.browser.closed = true;
    expect(await rig.watch.run(), 'closed');
    expect(rig.browser.calls, isNot(contains('Browser.close')));
  });

  test('a logged-in site closes after the grace period', () async {
    final rig = _Rig();
    rig.browser.show(_home);
    expect(await rig.watch.run(), 'logged-in');
    expect(rig.browser.closed, isTrue);
    expect(rig.jar.saves, greaterThanOrEqualTo(1));
    expect(rig.now, inInclusiveRange(12, 20));
  });

  test('a slow first render gets the grace period', () async {
    final rig = _Rig();
    rig.browser.show(_root);
    rig.script[16] = () => rig.browser.show(_login, password: true);
    rig.script[40] = () => rig.browser.show(_home);
    expect(await rig.watch.run(), 'logged-in');
    expect(rig.now, greaterThan(20));
  });

  test('the grace period restarts when the page changes state', () async {
    final rig = _Rig();
    rig.browser.show(_root);
    rig.script[18] = () => rig.browser.show(_root, ready: false);
    rig.script[20] = () => rig.browser.show(_root);
    expect(await rig.watch.run(), 'logged-in');
    expect(rig.now, greaterThan(20));
  });

  test('a password field on the same url is a login page too', () async {
    final rig = _Rig();
    rig.browser.show(_root, password: true);
    rig.script[3] = () => rig.browser.show(_root);
    expect(await rig.watch.run(), 'logged-in');
  });

  test('a login elsewhere counts, only the hold origin ends it', () async {
    final rig = _Rig();
    rig.browser.show('https://sso.example/login', password: true);
    rig.script[3] = () => rig.browser.show('https://sso.example/consent');
    rig.script[40] = () => rig.browser.show(_home);
    expect(await rig.watch.run(), 'logged-in');
    expect(rig.now, greaterThan(15));
  });

  test('a page still loading does not count', () async {
    final rig = _Rig(timeout: 20);
    rig.browser.show(_login, password: true);
    rig.script[2] = () => rig.browser.show(_home, ready: false);
    expect(await rig.watch.run(), 'timeout');
  });

  test('a closed window ends the watch quietly', () async {
    final rig = _Rig();
    rig.browser.show(_login, password: true);
    rig.script[2] = () => rig.browser.closed = true;
    expect(await rig.watch.run(), 'closed');
    expect(rig.browser.calls, isNot(contains('Browser.close')));
  });

  test('a dead connection waits for the window to go', () async {
    final rig = _Rig();
    rig.browser.dead = true;
    rig.script[3] = () => rig.browser.closed = true;
    expect(await rig.watch.run(), 'closed');
  });

  test('a window that cannot be told to close is still reported', () async {
    final rig = _Rig(timeout: 5);
    rig.browser.show(_root);
    rig.script[3] = () {
      rig.browser.dead = true;
      rig.jar.dead = true;
    };
    expect(await rig.watch.run(), 'timeout');
  });

  test('targets are attached once, broken and gone ones skipped', () async {
    final rig = _Rig();
    rig.browser.show(_login, password: true);
    rig.browser.show(_login, tid: 't2');
    rig.browser.pages['t2']!['broken'] = true;
    rig.script[3] = () {
      rig.browser.show(_home);
      rig.browser.pages.remove('t2');
    };
    expect(await rig.watch.run(), 'logged-in');
    expect(
      rig.browser.calls.where((m) => m == 'Target.attachToTarget'),
      hasLength(2),
    );
  });

  test('a reply that is no page state is skipped', () async {
    final rig = _Rig()..browser.show(_home);
    for (final bad in <Object>['not json', '{"url": 1}', 7]) {
      rig.browser.value = bad;
      expect(await rig.watch.views(), isEmpty, reason: '$bad');
    }
    rig.browser
      ..value = null
      ..attach = {};
    rig.browser.show(_home, tid: 't9');
    rig.browser.pages.remove('t1');
    expect(await rig.watch.views(), isEmpty);
  });

  test('cookies are saved while the window is open', () async {
    final rig = _Rig(timeout: 20);
    rig.browser.show(_root);
    await rig.watch.run();
    expect(rig.jar.saves, greaterThanOrEqualTo(4));
  });

  test('calls get their own short deadline', () async {
    final rig = _Rig(timeout: 3);
    rig.browser.show(_root);
    await rig.watch.run();
    expect(rig.browser.deadline, greaterThan(0));
  });

  test('a window opened on a login url needs no first sighting', () async {
    final rig = _Rig(seenLogin: true);
    rig.browser.show(_home);
    expect(await rig.watch.run(), 'logged-in');
    expect(rig.now, lessThan(10));
  });
}
