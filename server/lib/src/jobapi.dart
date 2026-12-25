/// Which calls are jobs (`jobs.dart`), how a replayed one runs, and the two
/// routes that show them.
///
/// ```text
/// GET  /api/busy              200 {"busy", "jobs": [{id, op, draftId, since}],
///                                  "failed": [{id, op, draftId, error}]}
/// POST /api/jobs/<id>/retry   202 {"retry": true}; 404 {"error": "not-found"}
/// ```
library;

import 'dart:async';

import 'package:draft_studio_server/src/api.dart';
import 'package:draft_studio_server/src/errors.dart';
import 'package:draft_studio_server/src/heldjobs.dart' as heldjobs;
import 'package:draft_studio_server/src/jobs.dart';
import 'package:draft_studio_server/src/json.dart';

/// The calls that wait on Claude: each is a job, so a restart in the middle
/// replays it.
const jobOps = ['brief', 'intake', 'ask', 'propose', 'retry'];

/// The retry route.
final retryRoute = RegExp(r'^/api/jobs/([^/]+)/retry$');

/// [fn] as a job when [op] is one; otherwise, or without a job store, as is.
Future<T> run<T>(
  Jobs? jobs,
  String op,
  String draftId,
  Json body,
  Future<T> Function() fn,
) => jobs == null || !jobOps.contains(op)
    ? fn()
    : jobs.run(op, draftId, body, fn);

/// A POST /api/drafts/`id`/`action` as a job; a held answer's retry (body
/// `{"retry": id}`) is the op "retry".
Future<T> route<T>(
  Jobs? jobs,
  String action,
  String draftId,
  Json body,
  Future<T> Function(String draftId, Json body) handler,
) {
  Future<T> work() => handler(draftId, body);
  final hold = body['retry'];
  return action == 'held' && hold is String
      ? run(jobs, 'retry', draftId, {'hold': hold}, work)
      : run(jobs, action, draftId, body, work);
}

/// GET /api/busy.
Json busy(Jobs? jobs) =>
    jobs?.busy() ?? {'busy': false, 'jobs': <Object?>[], 'failed': <Object?>[]};

/// Runs a job again from its file (the new server's side of a restart); not
/// when its answer landed.
Future<Object?> replay(Api api, Job job) async {
  if (heldjobs.ops.contains(job.op)) return await heldjobs.replay(api, job);
  if (!jobOps.contains(job.op)) {
    throw ValueError('unknown op ${job.op} in job ${job.id}');
  }
  if (api.d.store.landed(job.draftId, job.id)) return null;
  return switch (job.op) {
    'brief' => await api.brief(job.draftId, job.body),
    'intake' => await api.intake(job.draftId, job.body),
    'ask' => await api.ask(job.draftId, job.body),
    // "retry" is one of the held ops above.
    _ => await api.propose(job.draftId, job.body),
  };
}

/// POST /api/jobs/`id`/retry: the failed job run again, null when there is no
/// such one.
Future<void>? retry(Jobs? jobs, Api api, String jobId) =>
    jobs?.retry(jobId, (job) => replay(api, job));
