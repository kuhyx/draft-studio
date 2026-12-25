/// Claude calls that survive a restart of the server: each runs in its own unit
/// and is journaled in its job.
///
/// Inside a job (`jobs.dart`) a call writes `<job>/call-<k>/call.json`, starts
/// the `callrun` subcommand in a transient systemd unit (`detach.dart`) and
/// waits for `result.json`. `k` counts the calls of one run, so a replayed job
/// asks for the same folders: a finished call hands its answer back at once, a
/// running one is waited for, a dead one (no result, unit gone) is started
/// again once, then fails loudly. Outside a job (scripts, tests) the call runs
/// in this process.
library;

import 'dart:io';

import 'package:draft_studio_server/src/callio.dart';
import 'package:draft_studio_server/src/callrun.dart';
import 'package:draft_studio_server/src/claude.dart';
import 'package:draft_studio_server/src/clock.dart';
import 'package:draft_studio_server/src/detach.dart';
import 'package:draft_studio_server/src/jobs.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:path/path.dart' as p;

export 'package:draft_studio_server/src/callrun.dart' show procStart;

/// How often a waiting call looks for its answer.
const pollDelay = Duration(milliseconds: 100);

/// The first run, and one more when its unit died without an answer.
const attempts = 2;

/// Seconds a started unit may take to write its pid file.
const startupS = 30.0;

/// The [Claude] protocol over journaled, detached calls.
final class DurableClaude implements Claude {
  /// Journals the calls of [jobs] and starts them with [spawn]; [inner] answers
  /// the calls made outside a job.
  new(
    this.inner,
    this.jobs,
    this.spawn, {
    this.poll = pollDelay,
    this.sleep = Future<void>.delayed,
    this.clock = now,
  });

  /// Answers outside a job.
  final Claude inner;

  /// Knows the job of the running request.
  final Jobs jobs;

  /// Starts a unit.
  final Spawn spawn;

  /// The wait between two looks.
  final Duration poll;

  /// Waits.
  final Future<void> Function(Duration) sleep;

  /// Seconds since 1970.
  final double Function() clock;

  @override
  Future<Json> intake(Context ctx) async => switch (jobs.current()) {
    null => await inner.intake(ctx),
    final job => (await _call(job, 'intake', ctx))! as Json,
  };

  @override
  Future<Json> draft(Context ctx) async => switch (jobs.current()) {
    null => await inner.draft(ctx),
    final job => (await _call(job, 'draft', ctx))! as Json,
  };

  @override
  Future<String> ask(Context ctx) async => switch (jobs.current()) {
    null => await inner.ask(ctx),
    final job => '${await _call(job, 'ask', ctx)}',
  };

  @override
  Future<Json> rewrite(Context ctx) async => switch (jobs.current()) {
    null => await inner.rewrite(ctx),
    final job => (await _call(job, 'rewrite', ctx))! as Json,
  };

  @override
  Future<Json> fixCapture(Context ctx, Json capture, Json error) async =>
      switch (jobs.current()) {
        null => await inner.fixCapture(ctx, capture, error),
        final job =>
          (await _call(job, 'fix_capture', ctx, {
                'capture': capture,
                'error': error,
              }))!
              as Json,
      };

  Future<Object?> _call(
    Job job,
    String method,
    Context ctx, [
    Json extra = const {},
  ]) async {
    final cdir = p.join(job.dir, 'call-${job.nextCall()}');
    job.landing = false; // waiting for the unit: a stop may cut in here
    final out = await _journal(job, cdir, {
      'method': method,
      'ctx': ctxToJson(ctx),
      ...extra,
    });
    job.landing = true; // the answer is in: until the job ends, a stop waits
    if (out['ok'] != true) throw ClaudeError('${out['error']}');
    return out['value'];
  }

  Future<Json> _journal(Job job, String cdir, Json call) async {
    Directory(cdir).createSync();
    var started =
        readJson(p.join(cdir, 'call.json')) as Json? ??
        await _start(job, cdir, call, 0);
    while (true) {
      if (_result(cdir) case final out?) return out;
      if (!_alive(cdir, (started['started']! as num).toDouble())) {
        // It may have finished while we looked.
        if (_result(cdir) case final out?) return out;
        final next = (started['attempt']! as int) + 1;
        if (next >= attempts) {
          return {'ok': false, 'error': 'claude run died'};
        }
        started = await _start(job, cdir, started, next);
      }
      await sleep(poll);
    }
  }

  Json? _result(String cdir) => readJson(p.join(cdir, 'result.json')) as Json?;

  Future<Json> _start(Job job, String cdir, Json call, int attempt) async {
    final pidFile = File(p.join(cdir, 'pid'));
    if (pidFile.existsSync()) pidFile.deleteSync();
    final started = {...call, 'attempt': attempt, 'started': clock()};
    writeJson(p.join(cdir, 'call.json'), started);
    final k = p.basename(cdir).substring('call-'.length);
    try {
      await spawn(
        'ds-call-${job.id}-$k-$attempt',
        selfCommand(['callrun', cdir]),
        p.join(cdir, 'out.log'),
      );
    } on DetachError catch (e) {
      throw ClaudeError('$e');
    }
    return started;
  }

  // The unit still runs: its pid file names a live process of the same start
  // time.
  bool _alive(String cdir, double started) {
    final String line;
    try {
      line = File(p.join(cdir, 'pid')).readAsStringSync();
    } on PathNotFoundException {
      return clock() - started < startupS;
    }
    final [id, ...rest] = line.split(' ');
    final number = int.tryParse(id);
    return number != null && '${procStart(number)}' == rest.join(' ');
  }
}
