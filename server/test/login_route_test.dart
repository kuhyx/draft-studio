/// `POST /api/drafts/<id>/held/<hid>/login`: a detached login window, then the
/// server retries by itself (Python's `tests/test_login_route.py`; the spawner,
/// the lock wait and the record are in `loginwin_test`).
library;

import 'dart:async';
import 'dart:io';

import 'package:draft_studio_server/src/detach.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/log.dart';
import 'package:draft_studio_server/src/loginwin.dart' as loginwin;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/login_fakes.dart';
import 'support/web_rig.dart';

const _busy = {'error': 'profile-busy'};

/// A login hold, and a server whose login windows are the fake spawner.
Future<(Web, FakeSpawn, String, Json)> _armed() async {
  final spawn = FakeSpawn();
  final web = await Web.start(make: loginPage, spawn: spawn.call);
  web.app.server.logins.pause = const Duration(milliseconds: 5);
  final (did, held) = await web.hold();
  return (web, spawn, did, held);
}

String _path(String did, Object? hid) => '/api/drafts/$did/held/$hid/login';

Future<(int, Object?)> _post(
  Web web,
  String did,
  Object? hid, [
  Object body = const {'origin': origin},
]) => web.app.call('POST', _path(did, hid), body);

Future<void> _is(
  Future<(int, Object?)> reply,
  int status, [
  Object? body,
]) async {
  final (got, out) = await reply;
  expect(got, status);
  if (body != null) expect(out, body);
}

Future<void> _until(Future<bool> Function() check) async {
  for (var i = 0; i < 500; i++) {
    if (await check()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('never happened');
}

String _data(Web web) => p.join(web.app.root, 'data');

void main() {
  test('the window starts and its close releases the answer', () async {
    final (web, spawn, did, held) = await _armed();
    await _is(_post(web, did, held['id']), 202, {'started': true});
    expect(spawn.calls, [(origin, _data(web))]);
    expect(await web.releasedOf(did), isEmpty);
    web.launcher.make = loggedIn; // kuhy logged in
    spawn.windows.single.closed.complete(0);
    await _until(() async => (await web.releasedOf(did)).isNotEmpty);
    final out = await web.landed(did);
    expect(out['replacement'], contains('](assets/'));
  });

  test('a window closed without logging in still moves the hold', () async {
    // The card's spinner waits for the hold to change.
    final (web, spawn, did, held) = await _armed();
    expect(held['tries'], 0);
    await _is(_post(web, did, held['id']), 202);
    spawn.windows.single.closed.complete(0); // closed, still logged out
    await _until(() async => (await web.heldOf(did)).single['tries'] == 1);
    expect((await web.heldOf(did)).single['login'], [origin]);
  });

  test('a running window or a held profile is busy', () async {
    final (web, spawn, did, held) = await _armed();
    await _is(_post(web, did, held['id']), 202);
    await _is(_post(web, did, held['id']), 409, _busy);
    expect(spawn.calls, hasLength(1));
    spawn.windows.single.closed.complete(0);
    await web.app.server.logins.watching;
    final profile = p.join(_data(web), 'capture-profile');
    Directory(profile).createSync(recursive: true);
    Link(p.join(profile, 'SingletonLock')).createSync('host-$pid');
    await _is(_post(web, did, held['id']), 409, _busy);
    expect(spawn.calls, hasLength(1));
  });

  test('only an origin the hold lists is opened', () async {
    final (web, spawn, did, held) = await _armed();
    for (final body in <Object>[
      {'origin': 'https://evil.example'},
      {'origin': '$origin/'},
      {'origin': 1},
      <String, Object?>{},
      [origin],
    ]) {
      await _is(_post(web, did, held['id'], body), 400, {
        'error': 'bad-origin',
      });
    }
    expect(spawn.calls, isEmpty);
  });

  test('an unknown draft or hold is not found', () async {
    final (web, spawn, did, _) = await _armed();
    const missing = {'error': 'not-found'};
    await _is(_post(web, did, '0' * 16), 404, missing);
    await _is(_post(web, 'nodraft00000', '0' * 16), 404, missing);
    expect(spawn.calls, isEmpty);
  });

  test('a released hold lists no origin', () async {
    final (web, spawn, did, held) = await _armed();
    web.launcher.make = loggedIn;
    await web.retry(did, held['id']);
    await _is(_post(web, did, held['id']), 400, {'error': 'bad-origin'});
    expect(spawn.calls, isEmpty);
  });

  for (final (name, error) in <(String, Object)>[
    ('no program', const ProcessException('python3', [])),
    ('a unit that would not start', const DetachError('user manager down')),
  ]) {
    test('a spawn failure is a 502 and leaves no record: $name', () async {
      var broken = true;
      final spawn = FakeSpawn();
      final web = await Web.start(
        make: loginPage,
        spawn: (o, d, u) async =>
            // ignore: only_throw_errors, the two kinds a spawner fails with
            broken ? throw error : await spawn.call(o, d, u),
      );
      final (did, held) = await web.hold();
      await _is(_post(web, did, held['id']), 502, {'error': 'login-failed'});
      expect(loginwin.read(_data(web)), isNull);
      broken = false;
      await _is(_post(web, did, held['id']), 202); // nothing stayed running
      spawn.windows.single.closed.complete(0);
      await web.app.server.logins.watching;
    });
  }

  test('a cross origin or a foreign host is refused', () async {
    final (web, spawn, did, held) = await _armed();
    for (final headers in [
      {'Origin': 'http://evil.com'},
      {'Host': 'evil.com'},
    ]) {
      final (status, _) = await web.app.call('POST', _path(did, held['id']), {
        'origin': origin,
      }, headers);
      expect(status, 403);
    }
    expect(spawn.calls, isEmpty);
  });

  test('a failing retry is logged and the server keeps serving', () async {
    final (web, spawn, did, held) = await _armed();
    await _is(_post(web, did, held['id']), 202);
    web.launcher.make = () => Exception('chromium exploded');
    final logged = <String>[];
    final listening = log.onRecord.listen((r) => logged.add(r.message));
    addTearDown(listening.cancel);
    spawn.windows.single.closed.complete(0);
    await web.app.server.logins.watching;
    expect(logged, contains('login retry failed'));
    expect(await web.heldOf(did), isNotEmpty);
  });
}
