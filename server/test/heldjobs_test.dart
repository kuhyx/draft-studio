/// Decisions and retries as jobs: once, also across a restart (Python's
/// `tests/test_held_jobs.py`, `test_held_once.py`, `test_held_sweep.py`).
library;

import 'dart:async';

import 'package:draft_studio_server/src/capture/policy.dart';
import 'package:draft_studio_server/src/capture/spent.dart' as spent;
import 'package:draft_studio_server/src/capture/volatile.dart';
import 'package:draft_studio_server/src/heldapi.dart';
import 'package:draft_studio_server/src/heldsweep.dart' as heldsweep;
import 'package:draft_studio_server/src/json.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/held_rig.dart';

/// Allowed writes are journaled, then reach [writes]; [cut]: the server dies
/// right after.
class _SendPage extends ShotPage {
  new(this.writes, {this.cut = false}) : super(['Zapisz'], effects: effects);

  final List<Request> writes;
  final bool cut;

  @override
  Future<List<Request>> click(
    Target target, {
    required bool allowSubmit,
    required List<Request> allowed,
  }) async {
    final blocked = await super.click(
      target,
      allowSubmit: allowSubmit,
      allowed: allowed,
    );
    for (final request in effects[target.text] ?? const <Request>[]) {
      if (!allowed.contains(request)) continue;
      spent.note(request);
      writes.add(request);
      if (cut) await Completer<void>().future;
    }
    return blocked;
  }
}

/// Waits until [done], or fails.
Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 2000 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(done(), isTrue);
}

Object _boom() => Exception('chromium exploded');

void main() {
  late Rig rig;
  setUp(() => rig = Rig(jobs: true));

  String recPath(String did, Json h) =>
      p.join(rig.data, 'drafts', did, 'held', '${h['id']}.json');

  void edit(String did, Json h, Json slot) {
    final rec = readJson(recPath(did, h))! as Json;
    ((rec['shots']! as Json)['shot-1']! as Json).addAll(slot);
    writeJson(recPath(did, h), rec);
  }

  Future<List<Object?>> failedOf(String did) async =>
      (await rig.heldOf(did)).single['failed']! as List<Object?>;

  /// A grant or deny left running by a server that dies inside its capture.
  Future<(String, Json, String)> cutDecision(String op) async {
    rig.launcher.cutAt = 2; // run 1 holds the answer, run 2 is the decision's
    final (did, h) = await rig.hold();
    final rid = ridOf(h);
    unawaited(op == 'grant' ? rig.grant(rid) : rig.deny(rid));
    await rig.launcher.cut.future;
    expect(rig.jobsOf(op).single['status'], 'running');
    return (did, h, rid);
  }

  for (final op in ['grant', 'deny']) {
    test('a $op is a journaled job', () async {
      final (did, h) = await rig.hold();
      final rid = ridOf(h);
      expect((await (op == 'grant' ? rig.grant(rid) : rig.deny(rid))).$1, 200);
      final job = rig.jobsOf(op).single;
      expect(
        [job['status'], job['draftId'], (job['body']! as Json)['rid']],
        ['done', did, rid],
      );
      expect(await rig.releasedOf(did), hasLength(1));
    });

    test('a $op cut by a restart is run again by the next server', () async {
      final (did, _, _) = await cutDecision(op);
      await rig.restart();
      final out = (await rig.releasedOf(did)).single;
      expect(out['replacement'], contains('](assets/'));
      expect(await rig.heldOf(did), isEmpty);
      expect(rig.jobsOf(op).single['status'], 'done');
      expect(assetsOf(rig.store, did), hasLength(1));
    });
  }

  test('a grant cut after its write left never sends it again', () async {
    final writes = <Request>[];
    rig.launcher.make = () => _SendPage(writes);
    final (did, h) = await rig.hold();
    rig.launcher.make = () => _SendPage(writes, cut: true);
    unawaited(rig.grant(ridOf(h)));
    await _until(() => writes.isNotEmpty);
    await rig.restart(FakeLauncher(() => _SendPage(writes)));
    expect(writes, [savePost]);
    expect(await rig.releasedOf(did), hasLength(1));
    expect(rig.jobsOf('grant').single['status'], 'done');
  });

  test('two grants at once run the step and write once', () async {
    final writes = <Request>[];
    rig.launcher.make = () => _SendPage(writes);
    final (did, h) = await rig.hold();
    final rid = ridOf(h);
    final runs = rig.launcher.runs;
    final both = await Future.wait([rig.grant(rid), rig.grant(rid)]);
    expect([for (final r in both) r.$1], [200, 409]);
    expect(rig.launcher.runs, runs + 1);
    expect(writes, [savePost]);
    // The refused one must not take the hold away from the running one.
    final out = (await rig.releasedOf(did)).single;
    expect(out['replacement'], contains('](assets/'));
    expect(await rig.heldOf(did), isEmpty);
  });

  test('a replayed decision whose answer landed runs nothing', () async {
    final (did, h) = await rig.hold();
    expect((await rig.grant(ridOf(h))).$1, 200);
    final job = rig.jobsOf('grant').single;
    writeJson(p.join(rig.data, 'jobs', '${job['id']}', 'job.json'), {
      ...job,
      'status': 'running',
    });
    await rig.restart();
    expect(rig.launcher.runs, 0);
    expect(await rig.releasedOf(did), hasLength(1));
  });

  test('a granted request no job owns is asked again, not resent', () async {
    final (did, h) = await rig.hold();
    final rid = ridOf(h);
    rig.api.captures.pending.claim(rid);
    await rig.restart();
    await heldsweep.sweep(rig.api);
    final again = (await rig.heldOf(did)).single;
    expect(cardsOf(again), hasLength(1));
    expect(ridOf(again), isNot(rid));
    expect(await rig.releasedOf(did), isEmpty);
    expect((rig.jobsOf('retry').single['body']! as Json)['hold'], h['id']);
  });

  test('a busy slot is retried at boot', () async {
    final (did, h) = await rig.hold();
    edit(did, h, {'state': 'busy', 'rid': null});
    await rig.restart();
    await heldsweep.sweep(rig.api);
    final again = (await rig.heldOf(did)).single;
    expect(again['busy'], isFalse);
    expect(cardsOf(again), hasLength(1));
  });

  test('a hold whose captures all resolved is released at boot', () async {
    final (did, h) = await rig.hold();
    edit(did, h, {'state': 'done', 'rid': null, 'md': 'x'});
    await rig.restart();
    await heldsweep.sweep(rig.api);
    expect((readJson(recPath(did, h))! as Json)['status'], 'released');
  });

  test('a hold waiting on kuhy is left alone', () async {
    final (did, h) = await rig.hold();
    await rig.restart();
    await heldsweep.sweep(rig.api);
    expect(rig.launcher.runs, 0);
    expect((await rig.heldOf(did)).single['id'], h['id']);
    expect(rig.jobsOf('retry'), isEmpty);
  });

  test('a hold a replayed job is running is not swept twice', () async {
    final (did, _, _) = await cutDecision('grant');
    rig.boot(FakeLauncher()..cutAt = 1);
    final jobs = rig.api.jobs!;
    unawaited(Future.wait(jobs.resume((j) => rig.api.held(j.draftId, {}))));
    await heldsweep.sweep(rig.api);
    expect(rig.launcher.runs, 0);
    expect(rig.jobsOf('retry'), isEmpty);
    expect(await rig.releasedOf(did), isEmpty);
  });

  test('a resume that fails ends the hold as failed', () async {
    final (did, h, _) = await cutDecision('grant');
    await rig.restart(FakeLauncher(_boom));
    expect(await failedOf(did), [
      {'key': 'shot-1', 'reason': 'failed'},
    ]);
    expect(rig.jobsOf('grant').single['status'], 'failed');
    await rig.api.held(did, {
      'collect': [h['id']],
    });
    expect(await rig.heldOf(did), isEmpty);
  });

  test('a retry job that fails on replay ends the hold as failed', () async {
    rig.launcher.make = () => ShotPage(['Zapisz'])..password = true;
    final (did, h) = await rig.hold();
    rig.launcher.cutAt = 2;
    unawaited(rig.api.held(did, {'retry': h['id']}));
    await rig.launcher.cut.future;
    // The cut run above is not a job of its own: write one, as a button does.
    final jobs = rig.api.jobs!;
    unawaited(
      jobs.run('retry', did, {
        'hold': h['id'],
        'window': '',
      }, () => Completer<Json>().future),
    );
    await rig.restart(FakeLauncher(_boom));
    expect(await failedOf(did), [
      {'key': 'shot-1', 'reason': 'failed'},
    ]);
    expect(rig.jobsOf('retry').single['status'], 'failed');
  });

  test('a replayed retry of a collected hold or gone draft is done', () async {
    final (did, _) = await rig.hold();
    final jobs = rig.api.jobs!;
    for (final (draft, hold) in [(did, '0' * 16), ('nosuch', '0' * 16)]) {
      unawaited(
        jobs.run('retry', draft, {
          'hold': hold,
          'window': '',
        }, () => Completer<Json>().future),
      );
    }
    await rig.restart();
    expect(
      [for (final j in rig.jobsOf('retry')) j['status']],
      ['done', 'done'],
    );
  });

  test('without job files a decision and a retry still run', () async {
    rig = Rig();
    rig.launcher.make = () => ShotPage(['Zapisz'])..password = true;
    final (did, h) = await rig.hold();
    edit(did, h, {'state': 'busy'});
    rig.launcher.make = () => ShotPage(['Zapisz'], effects: effects);
    await heldsweep.sweep(rig.api);
    final card = (await rig.heldOf(did)).single;
    expect((await rig.grant(ridOf(card))).$1, 200);
    expect((await rig.grant('f' * 16)).$1, 404);
  });

  test('abandoning what is gone or done changes nothing', () async {
    final (did, h) = await rig.hold();
    final api = HeldApi(rig.api.shots());
    Future<void> abandon() => api.abandon(draftId: did, hid: '${h['id']}');
    await api.abandon(rid: 'f' * 16);
    await abandon(); // waits on kuhy's card: nothing it retries
    expect(cardsOf((await rig.heldOf(did)).single), hasLength(1));
    edit(did, h, {'state': 'login', 'origin': url, 'rid': null});
    await abandon();
    expect(await failedOf(did), hasLength(1));
    writeJson(recPath(did, h), {
      ...readJson(recPath(did, h))! as Json,
      'status': 'released',
      'result': <String, Object?>{},
    });
    await abandon();
    expect((readJson(recPath(did, h))! as Json)['status'], 'released');
  });
}
