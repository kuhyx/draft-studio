/// Long requests as files: a request that outlives the server process is
/// picked up again by the next one.
///
/// Every ask, proposal, brief and intake round writes
/// `<data>/jobs/<id>/job.json` before it does any work (the op, the draft, the
/// request body) and marks it done when the answer landed. The slow part, the
/// Claude call, runs in its own systemd unit and journals its answer in the
/// job's `call-<k>/` folder. A restart in between leaves the job `running`; the
/// next server replays it from the start: the journal hands every finished call
/// back at once, an unfinished one is waited for, so the answer lands once. A
/// replay that cannot finish is marked `failed`, listed by `GET /api/busy` and
/// run again by `POST /api/jobs/<id>/retry`.
library;

import 'dart:async';
import 'dart:io';

import 'package:draft_studio_server/src/clock.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/log.dart';
import 'package:path/path.dart' as p;

/// The job is at work, or the last server left it so.
const running = 'running';

/// The answer landed.
const done = 'done';

/// A replay could not finish.
const failed = 'failed';

/// How long a finished job's folder stays, in seconds.
const keepDoneS = 86400.0;

/// The nap between two looks of [Jobs.drain], in seconds.
const drainNapS = 0.05;

// Inside [Jobs] the name `running` is the method.
const String _running = running;

/// Does the work of a stored job again.
typedef Replay = FutureOr<Object?> Function(Job job);

/// One request's file.
class Job {
  /// A job kept in the folder [dir].
  new({
    required this.id,
    required this.op,
    required this.draftId,
    required this.body,
    required this.dir,
    this.status = _running,
    this.error = '',
    this.created = 0,
    this.landing = false,
    this.calls = 0,
  });

  /// The folder's name.
  final String id;

  /// Which request it is.
  final String op;

  /// The draft it works on.
  final String draftId;

  /// The request body.
  final Json body;

  /// Where its file and its calls are.
  final String dir;

  /// [running], [done] or [failed].
  String status;

  /// What went wrong.
  String error;

  /// When it started, in seconds.
  double created;

  /// Its answer arrived and is being written (a restart waits for that).
  bool landing;

  /// How many Claude calls this run has made.
  int calls;

  /// The index of the next Claude call of this run: replays count the same way.
  int nextCall() => calls++;
}

final Stopwatch _sinceStart = Stopwatch()..start();
double _monotonic() => _sinceStart.elapsedMicroseconds / 1e6;

Future<void> _sleep(Duration time) => Future<void>.delayed(time);

void _remove(String folder) {
  try {
    Directory(folder).deleteSync(recursive: true);
  } on FileSystemException catch (e) {
    log.fine('not removed: $folder: $e');
  }
}

/// The jobs of one data dir.
class Jobs {
  /// The jobs under the data dir [root].
  new(String root, {this.clock = now}) : dir = p.join(root, 'jobs');

  /// The jobs folder.
  final String dir;

  /// The time in seconds.
  final double Function() clock;

  final _active = <String, Job>{};
  final _failed = <String, Job>{};

  /// The job the running code works on.
  Job? current() => Zone.current[this] as Job?;

  /// `{"job": id}` while the running code works on a job: what lands carries
  /// it, so a replay lands once.
  Map<String, String> tag() => switch (current()) {
    final job? => {'job': job.id},
    null => {},
  };

  void _save(Job job) => writeJson(p.join(job.dir, 'job.json'), {
    'id': job.id,
    'op': job.op,
    'draftId': job.draftId,
    'body': job.body,
    'status': job.status,
    'error': job.error,
    'created': job.created,
  });

  Job? _load(String folder) {
    try {
      final raw = readJson(p.join(folder, 'job.json'));
      if (raw case {
        'id': final String id,
        'op': final String op,
        'draftId': final String draftId,
        'body': final Json body,
        'status': final String status,
        'error': final String error,
        'created': final num created,
      }) {
        return Job(
          id: id,
          op: op,
          draftId: draftId,
          body: body,
          dir: folder,
          status: status,
          error: error,
          created: created.toDouble(),
        );
      }
    } on FormatException catch (e) {
      log.fine('$folder: $e');
    } on FileSystemException catch (e) {
      log.fine('$folder: $e');
    }
    log.warning('job file $folder is unreadable: skipped');
    return null;
  }

  List<String> _folders() {
    final folder = Directory(dir);
    if (!folder.existsSync()) return const [];
    return [for (final entry in folder.listSync()) entry.path]..sort();
  }

  /// A job of [op] whose body has these [body] fields, in any status (its file
  /// is its record).
  Job? find(String op, [Map<String, String> body = const {}]) {
    for (final folder in _folders()) {
      final job = _load(folder);
      if (job != null &&
          job.op == op &&
          body.entries.every((e) => job.body[e.key] == e.value)) {
        return job;
      }
    }
    return null;
  }

  /// Does [fn] as a job (the live path of one request). The job file is written
  /// before this returns.
  Future<T> run<T>(
    String op,
    String draftId,
    Json body,
    FutureOr<T> Function() fn,
  ) {
    final fresh = !Directory(dir).existsSync();
    final at = clock();
    final id = '${(at * 1000).toInt().toRadixString(16)}-${tokenHex(3)}';
    final folder = p.join(dir, id);
    Directory(folder).createSync(recursive: true);
    Process.runSync('chmod', ['700', if (fresh) dir, folder]);
    final job = Job(
      id: id,
      op: op,
      draftId: draftId,
      body: body,
      dir: folder,
      created: at,
    );
    _save(job);
    return _execute(job, fn, live: true);
  }

  Future<T> _execute<T>(
    Job job,
    FutureOr<T> Function() fn, {
    required bool live,
  }) async {
    _active[job.id] = job;
    try {
      final T out;
      try {
        out = await runZoned(fn, zoneValues: {this: job});
      } on Object catch (e) {
        // A live request answered its client with the error; a replay has
        // nobody to tell.
        _end(job, live ? done : failed, '${e.runtimeType}: $e');
        rethrow;
      }
      _end(job, done, '');
      return out;
    } finally {
      _active.remove(job.id);
    }
  }

  void _end(Job job, String status, String error) {
    job
      ..status = status
      ..error = error
      ..landing = false;
    _save(job);
    if (status == failed) _failed[job.id] = job;
  }

  /// Replays every job the last server left running, lists the failed ones and
  /// removes old done ones. The futures end with their replays and never throw.
  List<Future<void>> resume(Replay replay) {
    final started = <Future<void>>[];
    for (final folder in _folders()) {
      final job = _load(folder);
      if (job == null) continue;
      if (job.status == _running) {
        started.add(_start(job, replay));
      } else if (job.status == failed) {
        _failed[job.id] = job;
      } else if (clock() - job.created > keepDoneS) {
        _remove(folder);
      }
    }
    return started;
  }

  Future<void> _start(Job job, Replay replay) {
    _active[job.id] = job;
    return Future.microtask(() => _replay(job, replay));
  }

  Future<void> _replay(Job job, Replay replay) async {
    try {
      await _execute<Object?>(job, () => replay(job), live: false);
    } on Object catch (e, stack) {
      log.severe('job ${job.id} (${job.op}) failed on replay', e, stack);
    }
  }

  /// Runs a failed job again (its failed calls are asked again); null when
  /// there is no such failed job.
  Future<void>? retry(String jobId, Replay replay) {
    final job = _failed.remove(jobId);
    if (job == null) return null;
    for (final entry in Directory(job.dir).listSync()) {
      if (!p.basename(entry.path).startsWith('call-')) continue;
      final result = readJson(p.join(entry.path, 'result.json'));
      if (result is! Map || result['ok'] != true) _remove(entry.path);
    }
    job
      ..status = _running
      ..error = '';
    _save(job);
    return _start(job, replay);
  }

  /// The jobs in flight right now (live requests and replays).
  List<Job> running() => [..._active.values];

  /// GET /api/busy: the jobs in flight and the failed ones, from memory (no
  /// disk, no fork).
  Json busy() => {
    'busy': _active.isNotEmpty,
    'jobs': [
      for (final j in _active.values)
        {'id': j.id, 'op': j.op, 'draftId': j.draftId, 'since': j.created},
    ],
    'failed': [
      for (final j in _failed.values)
        {'id': j.id, 'op': j.op, 'draftId': j.draftId, 'error': j.error},
    ],
  };

  /// Waits until no job is writing its answer (a stop must not cut that in
  /// two); false after [timeout].
  Future<bool> drain(
    Duration timeout, {
    Future<void> Function(Duration) sleep = _sleep,
    double Function() clock = _monotonic,
  }) async {
    final deadline = clock() + timeout.inMicroseconds / 1e6;
    while (_active.values.any((j) => j.landing)) {
      if (clock() >= deadline) return false;
      await sleep(Duration(microseconds: (drainNapS * 1e6).round()));
    }
    return true;
  }
}
