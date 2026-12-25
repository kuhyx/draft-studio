import 'dart:async';
import 'dart:io';

import 'package:draft_studio_server/src/errors.dart';
import 'package:draft_studio_server/src/jobs.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/temp.dart';

void main() {
  late String root;
  setUp(() => root = tempDir());

  Jobs jobsOf() => Jobs(root);
  String jobsDir() => p.join(root, 'jobs');
  String onlyJob() => Directory(jobsDir()).listSync().single.path;
  Json record(String folder) => readJson(p.join(folder, 'job.json'))! as Json;
  Object? boom(Job job) => throw StateError('claude run died');

  /// The server dies in the middle of the request: the work never ends.
  String die(String op, [Json body = const {}]) {
    final jobs = jobsOf();
    final before = Directory(jobs.dir).existsSync()
        ? Directory(jobs.dir).listSync().length
        : 0;
    unawaited(jobs.run(op, 'd1', body, () => Completer<void>().future));
    expect(Directory(jobs.dir).listSync(), hasLength(before + 1));
    return onlyJob();
  }

  test('run writes the job before the work and marks it done', () async {
    final jobs = jobsOf();
    Json? seen;
    final out = await jobs.run('ask', 'd1', {'q': 1}, () async {
      await Future<void>.value();
      final job = jobs.current()!;
      seen = record(job.dir);
      expect(job.landing, isFalse);
      expect(jobs.tag(), {'job': job.id});
      expect([job.nextCall(), job.nextCall()], [0, 1]);
      return 'answer';
    });
    expect(out, 'answer');
    expect(seen, containsPair('status', 'running'));
    expect(seen, containsPair('op', 'ask'));
    expect(seen, containsPair('body', {'q': 1}));
    expect(jobs.current(), isNull);
    expect(jobs.tag(), isEmpty);
    final folder = onlyJob();
    expect(record(folder)['status'], 'done');
    expect(Directory(folder).statSync().mode & 511, 448); // 0700
    expect(Directory(jobs.dir).statSync().mode & 511, 448);
  });

  test('a failing request is done with its error and still throws', () async {
    final jobs = jobsOf();
    await expectLater(
      jobs.run('ask', 'd1', {}, () => throw const ValueError('bad')),
      throwsA(isA<ValueError>()),
    );
    expect(record(onlyJob())['status'], 'done');
    expect(record(onlyJob())['error'], 'ValueError: bad');
    expect(jobs.running(), isEmpty);
  });

  test('busy lists the running jobs from memory', () async {
    final jobs = jobsOf();
    late Json inside;
    late List<Job> live;
    await jobs.run('propose', 'd1', {}, () {
      inside = jobs.busy();
      live = jobs.running();
    });
    expect(inside['busy'], isTrue);
    final [one] = inside['jobs']! as List;
    expect(one, containsPair('op', 'propose'));
    expect(one, containsPair('draftId', 'd1'));
    expect(live.single.op, 'propose');
    expect(jobs.busy(), {
      'busy': false,
      'jobs': <Object?>[],
      'failed': <Object?>[],
    });
  });

  test('find matches the op and the body fields', () async {
    final jobs = jobsOf();
    expect(jobs.find('ask'), isNull);
    await jobs.run('ask', 'd1', {'q': 'why'}, () {});
    expect(jobs.find('ask')!.draftId, 'd1');
    expect(jobs.find('ask', {'q': 'why'})!.status, done);
    expect(jobs.find('ask', {'q': 'other'}), isNull);
    expect(jobs.find('brief'), isNull);
  });

  test('resume replays a running job once and marks it done', () async {
    final folder = die('ask', {'q': 2});
    expect(record(folder)['status'], 'running');
    final replayed = <Job>[];
    final second = jobsOf();
    final started = second.resume(replayed.add);
    // Listed as busy before the replay even starts.
    expect(replayed, isEmpty);
    expect(second.busy()['busy'], isTrue);
    await Future.wait(started);
    expect(
      [for (final j in replayed) (j.op, j.draftId, '${j.body}')],
      [('ask', 'd1', '{q: 2}')],
    );
    expect(record(folder)['status'], 'done');
    await Future.wait(jobsOf().resume(replayed.add));
    expect(replayed, hasLength(1));
  });

  test('a replay that fails is listed and can be retried', () async {
    die('brief');
    final second = jobsOf();
    await Future.wait(second.resume(boom));
    final [item] = second.busy()['failed']! as List;
    expect(item, containsPair('op', 'brief'));
    expect((item as Map)['error'], 'StateError: Bad state: claude run died');
    expect(second.busy()['busy'], isFalse);
    final ok = <String>[];
    final id = item['id'] as String;
    final again = second.retry(id, (job) => ok.add(job.id));
    await again!;
    expect(ok, [id]);
    expect(second.busy()['failed'], isEmpty);
    expect(second.retry('nope', (job) {}), isNull);
    expect(second.retry(id, (job) {}), isNull); // no longer failed
  });

  test('old done jobs are pruned and an unreadable file is skipped', () async {
    var at = 1000.0;
    final jobs = Jobs(root, clock: () => at);
    await jobs.run('ask', 'd1', {}, () {});
    void broken(String name, List<int>? bytes) {
      final folder = Directory(p.join(jobs.dir, name))..createSync();
      if (bytes != null) {
        File(p.join(folder.path, 'job.json')).writeAsBytesSync(bytes);
      }
    }

    broken('torn', '{'.codeUnits);
    broken('list', '[1]'.codeUnits);
    broken('binary', [0xff, 0xfe]);
    broken('empty', null);
    // Young done jobs stay.
    expect(Jobs(root, clock: () => at).resume((job) {}), isEmpty);
    expect(Directory(jobs.dir).listSync(), hasLength(5));
    at += 3 * 86400;
    Jobs(root, clock: () => at).resume((job) {});
    expect(
      {for (final e in Directory(jobs.dir).listSync()) p.basename(e.path)},
      {'torn', 'list', 'binary', 'empty'},
    );
  });

  test('drain waits until no job is landing', () async {
    final jobs = jobsOf();
    var tick = 0.0;
    await jobs.run('ask', 'd1', {}, () async {
      final job = jobs.current()!..landing = true;
      var naps = 0;
      final drained = await jobs.drain(
        const Duration(seconds: 5),
        sleep: (time) async {
          expect(time, const Duration(milliseconds: 50));
          job.landing = ++naps < 3;
        },
        clock: () => tick++,
      );
      expect(drained, isTrue);
      expect(naps, 3);
    });
    final stuck = jobsOf();
    await stuck.run('ask', 'd1', {}, () async {
      stuck.current()!.landing = true;
      expect(
        await stuck.drain(
          const Duration(seconds: 2),
          sleep: (time) async {},
          clock: () => tick++,
        ),
        isFalse,
      );
      // The real clock and nap.
      expect(await stuck.drain(const Duration(milliseconds: 60)), isFalse);
    });
  });

  test('a failed job stays listed across restarts and a retry asks the '
      'failed calls again', () async {
    final folder = die('ask');
    await Future.wait(jobsOf().resume(boom));
    final third = jobsOf();
    expect(third.resume(boom), isEmpty);
    final [item] = third.busy()['failed']! as List;
    for (final (name, ok) in const [('call-1', false), ('call-2', true)]) {
      Directory(p.join(folder, name)).createSync();
      File(p.join(folder, name, 'result.json'))
          .writeAsStringSync(encode({'ok': ok}));
    }
    Directory(p.join(folder, 'call-3')).createSync(); // it died: no result
    // One that cannot be removed only stays behind.
    final stuck = p.join(folder, 'call-0');
    Directory(stuck).createSync();
    File(p.join(stuck, 'x')).createSync();
    Process.runSync('chmod', ['500', stuck]);
    addTearDown(() => Process.runSync('chmod', ['700', stuck]));
    await third.retry((item as Map)['id'] as String, (job) {})!;
    final left = {
      for (final e in Directory(folder).listSync())
        if (p.basename(e.path).startsWith('call-')) p.basename(e.path),
    };
    expect(left, {'call-0', 'call-2'});
  });
}
