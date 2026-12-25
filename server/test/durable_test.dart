/// durable: Claude calls that run in their own unit and are journaled in the
/// job.
library;

import 'dart:async';
import 'dart:io';

import 'package:draft_studio_server/src/callrun.dart' as callrun;
import 'package:draft_studio_server/src/claude.dart';
import 'package:draft_studio_server/src/claude_fake.dart';
import 'package:draft_studio_server/src/detach.dart';
import 'package:draft_studio_server/src/durable.dart';
import 'package:draft_studio_server/src/jobs.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/claude_ctx.dart';
import 'support/temp.dart';

final Context _ctx = ctx(
  brief: 'b',
  text: 'one two three',
  sel: (0, 3),
  instruction: 'q',
);
const _answer = "[en] About 'one': q";

/// Stands in for systemd-run: [run] executes the call at once, like the unit
/// would.
final class _Spawner {
  new({this.run = true});

  final bool run;
  final calls = <String>[];

  Future<void> spawn(String unit, List<String> argv, String? log) async {
    calls.add(unit);
    if (run) await callrun.main([argv.last], factory: FakeClaude.new);
  }
}

typedef _Rig = ({
  Jobs jobs,
  DurableClaude claude,
  _Spawner spawn,
  List<Duration> naps,
});

String _callDir(Jobs jobs) =>
    p.join(Directory(jobs.dir).listSync().single.path, 'call-0');

void main() {
  late String root;

  setUp(() {
    ownEnvironment();
    root = tempDir();
  });

  /// [onNap] runs in each wait, with the number of waits so far.
  _Rig rig({
    bool run = true,
    Spawn? spawn,
    FutureOr<void> Function(int, Jobs)? onNap,
    double step = 1,
  }) {
    var time = 1000.0;
    final spawner = _Spawner(run: run);
    final naps = <Duration>[];
    final jobs = Jobs(root);
    final claude = DurableClaude(
      FakeClaude(),
      jobs,
      spawn ?? spawner.spawn,
      poll: const Duration(seconds: 1),
      sleep: (d) async {
        naps.add(d);
        time += step;
        await onNap?.call(naps.length, jobs);
      },
      clock: () => time,
    );
    return (jobs: jobs, claude: claude, spawn: spawner, naps: naps);
  }

  Future<void> answer(Jobs jobs) =>
      callrun.main([_callDir(jobs)], factory: FakeClaude.new);

  Matcher died(String part) => throwsA(
    isA<ClaudeError>().having((e) => '$e', 'message', contains(part)),
  );

  test('outside a job the call runs in process', () async {
    final r = rig();
    const Json cap = {'steps': <Object?>[], 'highlight': <String, Object?>{}};
    expect(await r.claude.ask(_ctx), _answer);
    expect((await r.claude.intake(_ctx))['questions'], isNotEmpty);
    expect((await r.claude.draft(_ctx))['text'], isNotEmpty);
    expect((await r.claude.rewrite(_ctx))['replacement'], isNotEmpty);
    expect((await r.claude.fixCapture(_ctx, cap, {}))['steps'], isEmpty);
    expect(r.spawn.calls, isEmpty);
  });

  test('inside a job the call runs in a unit of its own', () async {
    final r = rig();
    final out = await r.jobs.run('ask', 'd1', {}, () => r.claude.ask(_ctx));
    expect(out, _answer);
    final unit = r.spawn.calls.single;
    expect(unit, startsWith('ds-call-'));
    expect(unit, endsWith('-0-0'));
    final call = readJson(p.join(_callDir(r.jobs), 'call.json'))! as Json;
    expect(call['method'], 'ask');
    expect(call['attempt'], 0);
    expect(call['started'], 1000.0);
  });

  test('every method goes through the journal', () async {
    final r = rig();
    const Json cap = {
      'steps': <Object?>[],
      'highlight': {'text': 'x'},
    };
    final got = await r.jobs.run(
      'brief',
      'd1',
      {},
      () async => [
        await r.claude.intake(_ctx),
        await r.claude.draft(_ctx),
        await r.claude.rewrite(_ctx),
        await r.claude.fixCapture(_ctx, cap, {'text': 'x', 'seen': <String>[]}),
      ],
    );
    expect(got[0]['questions'], isNotEmpty);
    expect(got[1]['text'], isNotEmpty);
    expect(got[2]['replacement'], isNotEmpty);
    expect(got[3]['steps'], isEmpty);
    expect(r.spawn.calls, hasLength(4));
  });

  test('a replayed job takes the stored result and spawns nothing', () async {
    final r = rig();
    final answered = Completer<void>();
    // The server dies after the unit answered, before the job ends.
    unawaited(
      r.jobs.run('ask', 'd1', {}, () async {
        await r.claude.ask(_ctx);
        answered.complete();
        await Completer<void>().future;
      }),
    );
    await answered.future;
    final next = rig(run: false);
    final again = <String>[];
    await Future.wait(
      next.jobs.resume((job) async => again.add(await next.claude.ask(_ctx))),
    );
    expect(again, [_answer]);
    expect(next.spawn.calls, isEmpty);
    expect(r.spawn.calls, hasLength(1));
  });

  test('a failure the unit reported is a ClaudeError', () async {
    final r = rig();
    final bad = ctx(brief: '[fail]', text: 'x');
    await expectLater(
      r.jobs.run('brief', 'd1', {}, () => r.claude.intake(bad)),
      died('fake failure'),
    );
  });

  test('a unit that never starts is retried once, then fails', () async {
    final r = rig(run: false);
    await expectLater(
      r.jobs.run('ask', 'd1', {}, () => r.claude.ask(_ctx)),
      died('died'),
    );
    expect(
      [for (final u in r.spawn.calls) u.substring(u.length - 3)],
      ['0-0', '0-1'],
    );
  });

  test('a unit that answers late is waited for', () async {
    final r = rig(
      run: false,
      onNap: (n, jobs) async {
        if (n == 3) await answer(jobs);
      },
    );
    expect(
      await r.jobs.run('ask', 'd1', {}, () => r.claude.ask(_ctx)),
      _answer,
    );
    expect(r.naps, hasLength(3));
    expect(r.spawn.calls, hasLength(1));
  });

  test('a running unit is alive, a gone one is dead', () async {
    final mine = '$pid ${callrun.procStart(pid)}';
    // Each wait is far beyond the start-up grace: only the pid file keeps the
    // call alive.
    final r = rig(
      run: false,
      step: 100,
      onNap: (n, jobs) async {
        final file = File(p.join(_callDir(jobs), 'pid'));
        if (n == 1) file.writeAsStringSync(mine);
        // The same pid number, another process.
        if (n == 2) file.writeAsStringSync('$pid 1');
        if (n == 3) await answer(jobs);
      },
    );
    expect(
      await r.jobs.run('ask', 'd1', {}, () => r.claude.ask(_ctx)),
      _answer,
    );
    expect(r.spawn.calls, hasLength(2));
  });

  test('a spawn failure is a ClaudeError', () async {
    final r = rig(
      spawn: (unit, argv, log) async => throw const DetachError('no systemd'),
    );
    await expectLater(
      r.jobs.run('ask', 'd1', {}, () => r.claude.ask(_ctx)),
      died('no systemd'),
    );
  });

  test('landing is marked after the answer', () async {
    final r = rig();
    final flags = <bool>[];
    await r.jobs.run('ask', 'd1', {}, () async {
      final job = r.jobs.current()!;
      await r.claude.ask(_ctx);
      flags.add(job.landing);
      await r.claude.ask(_ctx);
      flags.add(job.landing);
    });
    expect(flags, [true, true]);
    expect(r.jobs.busy()['busy'], isFalse);
  });

  test('an answer that lands while the unit is checked is taken', () async {
    final jobs = Jobs(root);
    final spawner = _Spawner(run: false);
    var looks = 0;
    final claude = DurableClaude(
      FakeClaude(),
      jobs,
      spawner.spawn,
      clock: () {
        // The second look at the clock is the check for a unit with no pid.
        if (++looks < 2) return 0;
        writeJson(p.join(_callDir(jobs), 'result.json'), {
          'ok': true,
          'value': 'late',
        });
        return 1e12;
      },
    );
    expect(await jobs.run('ask', 'd1', {}, () => claude.ask(_ctx)), 'late');
    expect(spawner.calls, hasLength(1));
  });
}
