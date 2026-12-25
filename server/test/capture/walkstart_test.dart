/// A session walk never starts ON a login page, and a login route that moves on
/// by itself is no login stop.
///
/// Incident (kuhy, 2026-11-27): a held walk of a panel's login URL kept failing
/// login-required although kuhy was logged in: the SPA shows its login route
/// for a moment before it redirects client-side.
library;

import 'package:draft_studio_server/src/capture/errors.dart' as errors;
import 'package:draft_studio_server/src/capture/runner.dart';
import 'package:draft_studio_server/src/capture/spec.dart';
import 'package:test/test.dart';

import '../support/capture_fakes.dart';

const _origin = 'https://panel.cyberfolks.pl';
const _login = '$_origin/security/login';
const _shares = '$_origin/your-data/shares';
const _dash = '$_origin/dashboard';

Map<String, Object?> _shot(String name, [Map<String, Object?>? more]) => {
  'shot': {'name': name, 'highlight': null, ...?more},
};

/// The plan held before the fix: captures repeat the login URL as their start.
Spec _heldWalk() => parse({
  'url': _login,
  'name': 'cf-odnow-logowanie',
  'steps': [
    _shot('cf-odnow-logowanie', {'fresh': true, 'url': _login}),
    {'goto': _shares},
    {
      'click': {'text': 'ZALOGUJ JAKO', 'nth': 1},
    },
    {'wait': 'Domeny'},
    _shot('cf-odnow-domeny'),
    {'click': 'Domeny'},
    _shot('cf-odnow-menu'),
  ],
});

Iterable<Object?> _gotos(FakePage page) =>
    page.calls.where((c) => c.first == 'goto').map((c) => c[1]);

Iterable<String> _names(List<(String, Object)> shots) => shots.map((s) => s.$1);

Spec _waiting() => parse({
  'url': _shares,
  'name': 's',
  'steps': [
    {'wait': 'Domeny'},
  ],
  'highlight': null,
});

void main() {
  test('the held plan starts at its first goto, not the login page', () async {
    final page = FakePage(['ZALOGUJ JAKO', 'Domeny']);
    final shots = await runAll(page, _heldWalk());
    expect(_names(shots), [
      'cf-odnow-logowanie',
      'cf-odnow-domeny',
      'cf-odnow-menu',
    ]);
    // The login URL once: the logged-out shot, in its own context.
    expect(_gotos(page), [_login, _shares]);
    expect(page.calls.sublist(0, 6), [
      ['fresh'],
      ['goto', _login],
      ['shot'],
      ['clear'],
      ['unfresh'],
      ['goto', _shares],
    ]);
  });

  test('a walk whose first step is a click starts at the root', () async {
    final walk = parse({
      'url': _login,
      'name': 'w',
      'steps': [
        _shot('login', {'fresh': true, 'url': _login}),
        {'click': 'Domeny'},
        _shot('next'),
      ],
    });
    final page = FakePage(['Domeny']);
    expect(_names(await runAll(page, walk)), ['login', 'next']);
    expect(_gotos(page), [_login, '$_origin/']);
  });

  test('a session that still lands on the login page needs it', () async {
    // Logged out: the site sends it to the login.
    final page = FakePage(['Domeny'], redirects: {_shares: _login});
    await expectLater(
      runAll(page, _heldWalk()),
      throwsA(
        isA<errors.LoginRequired>().having((e) => e.extra, 'extra', {
          'origin': _origin,
          'url': _login,
        }),
      ),
    );
  });

  test('a login route that redirects client-side is logged in', () async {
    final page = FakePage(
      ['Domeny'],
      redirects: {_shares: _login},
      late: {_login: _dash},
    );
    expect(_names(await runAll(page, _waiting())), ['s']);
    expect(page.calls, contains(equals(['settle', loginSettle])));
    expect(loginSettle, const Duration(seconds: 5));
  });

  test('a login page that stays is login-required after settling', () async {
    final page = FakePage(['Domeny'], redirects: {_shares: _login});
    await expectLater(
      runAll(page, _waiting()),
      throwsA(isA<errors.LoginRequired>()),
    );
    expect(page.calls, contains(equals(['settle', loginSettle])));
  });

  test('a password field that goes away counts as logged in', () async {
    final walk = parse({
      'url': _shares,
      'name': 's',
      'steps': <Object?>[],
      'highlight': null,
    });
    final page = FakePage([], late: {_shares: _dash})..password = true;
    expect(_names(await runAll(page, walk)), ['s']);
  });
}
