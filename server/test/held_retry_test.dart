/// The held answer's retry is one job: the card's button, the login window's
/// end, a restart (Python's `tests/test_held_retry.py`).
library;

import 'dart:async';

import 'package:draft_studio_server/src/api.dart';
import 'package:draft_studio_server/src/capture/service.dart';
import 'package:draft_studio_server/src/claude_fake.dart';
import 'package:draft_studio_server/src/gmail.dart';
import 'package:draft_studio_server/src/jobs.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/loginwin.dart' as loginwin;
import 'package:draft_studio_server/src/resume.dart';
import 'package:draft_studio_server/src/store.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/held_rig.dart';
import 'support/login_fakes.dart';
import 'support/web_rig.dart';

/// A login window's unit after a restart: already gone.
class _Dead implements loginwin.Window {
  @override
  Future<int?> poll() async => 0;

  @override
  Future<int> wait() async => 0;
}

/// The next server over the same data, without a socket: it takes up what was
/// left.
class _Next extends Resumable {
  new(String data, this.launcher)
    : deps = Deps(
        store: Store(data),
        claude: FakeClaude(),
        gmail: FakeGmail(p.join(data, 'gmail-fake.json')),
        dist: data,
        locales: data,
        build: 'b1',
        jobs: Jobs(data),
      ) {
    captures = CaptureService(deps.store, launcher: launcher);
  }

  final FakeLauncher launcher;

  @override
  final Deps deps;

  @override
  late final CaptureService captures;

  @override
  late final loginwin.LoginWindows logins = loginwin.LoginWindows(
    deps.store.root,
    retryHeld,
    unitWindow: (unit) => _Dead(),
  );
}

String _data(Web web) => p.join(web.app.root, 'data');

List<Json> _jobs(Web web) => jobsUnder(_data(web), 'retry');

Object? _tries(Web web, String did, Object? hid) =>
    (readJson(p.join(_data(web), 'drafts', did, 'held', '$hid.json'))!
        as Json)['tries'];

Future<void> _until(Future<bool> Function() check) async {
  for (var i = 0; i < 500; i++) {
    if (await check()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('never happened');
}

/// A login hold whose window kuhy has open.
Future<(Web, String, Json, FakeSpawn)> _openWindow({int cutAt = 0}) async {
  final spawn = FakeSpawn();
  final web = await Web.start(
    make: loginPage,
    jobs: Jobs.new,
    spawn: spawn.call,
  );
  web.launcher.cutAt = cutAt;
  web.app.server.logins.pause = const Duration(milliseconds: 5);
  final (did, held) = await web.hold();
  expect(
    await web.call('POST', '/api/drafts/$did/held/${held['id']}/login', {
      'origin': origin,
    }),
    isA<(int, Json)>().having((r) => r.$1, 'status', 202),
  );
  return (web, did, held, spawn);
}

Future<_Next> _restart(Web web, FakeLauncher launcher) async {
  await web.app.close();
  final next = _Next(_data(web), launcher);
  await Future.wait(next.resumeJobs());
  return next;
}

void main() {
  test('a retry with no login window runs as a job', () async {
    final web = await Web.start(make: loginPage, jobs: Jobs.new);
    final (did, held) = await web.hold();
    web.launcher.make = loggedIn;
    final listing = await web.retry(did, held['id']);
    expect(listing['held'], isEmpty);
    expect(listing['released'], hasLength(1));
    final job = _jobs(web).single;
    expect(
      (job['status'], job['draftId'], (job['body']! as Json)['hold']),
      ('done', did, held['id']),
    );
  });

  test('the login window closing runs the retry job once', () async {
    final (web, did, held, spawn) = await _openWindow();
    final unit = loginwin.read(_data(web))!.unit;
    web.launcher.make = loggedIn;
    spawn.windows.single.closed.complete(0);
    await _until(() async => (await web.releasedOf(did)).isNotEmpty);
    await _until(() async => loginwin.read(_data(web)) == null);
    final job = _jobs(web).single;
    expect(job['body'], {'hold': held['id'], 'window': unit});
    expect(job['status'], 'done');
    expect(_tries(web, did, held['id']), 1);
  });

  test('a retry cut by a restart runs once, not twice', () async {
    // Run 2 is the retry: the server dies inside it.
    final (web, did, held, spawn) = await _openWindow(cutAt: 2);
    web.launcher.make = loggedIn;
    spawn.windows.single.closed.complete(0);
    await web.launcher.cut.future;
    expect(_jobs(web).single['status'], 'running');
    expect(loginwin.read(_data(web)), isNotNull);

    final again = FakeLauncher(loggedIn);
    final next = await _restart(web, again);
    await next.resumeLogin();
    expect(
      again.runs,
      1,
      reason: 'the job and the adopted window both retried',
    );
    final listing = await Api(next.deps, next.captures).listing(did);
    expect(listing['released'], hasLength(1));
    expect(loginwin.read(_data(web)), isNull);
    expect(_tries(web, did, held['id']), 1);
    expect(_jobs(web), hasLength(1));
  });

  test('a finished retry whose window file stayed is not run again', () async {
    final (web, did, _, spawn) = await _openWindow();
    final record = loginwin.read(_data(web))!;
    web.launcher.make = loggedIn;
    spawn.windows.single.closed.complete(0);
    await _until(() async => loginwin.read(_data(web)) == null);
    await _until(() async => _jobs(web).single['status'] == 'done');
    expect(await web.releasedOf(did), hasLength(1));
    // As if killed between the job and the clear.
    loginwin.write(_data(web), record);

    final again = FakeLauncher(loggedIn);
    final next = await _restart(web, again);
    await next.resumeLogin();
    expect(again.runs, 0);
    expect(loginwin.read(_data(web)), isNull);
    expect(_jobs(web), hasLength(1));
  });
}
