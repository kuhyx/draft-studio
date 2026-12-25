/// Grant, deny and retry of a held answer as jobs (`jobs.dart`): a restart in
/// the middle re-runs them.
///
/// A grant or deny re-runs the capture of a permission request and then moves
/// the held answer's slot ([HeldApi.decided]). Both steps are one job
/// `{"rid", "body"}` (the request id and the grant's `allow` body, so a replay
/// claims exactly what kuhy clicked), written before the request is claimed.
///
/// Replay (the next server):
///
/// - the held slot no longer waits on `rid`: the run landed, nothing to do (a
///   granted write is never sent twice because a job was only marked "done"
///   late);
/// - else the request is pending (cut before its claim) or already
///   granted/denied (cut mid-run): the same decision runs again from the stored
///   record (`resume`), queued behind a running capture instead of refused as
///   busy. A granted write leaves at most once per grant: the run journals it
///   before it leaves (`capture/spent.dart`).
///
/// A retry job `{"hold", "window"}` (the card's retry button, or the end of a
/// login window) runs [HeldApi.retry], which writes the job id into the record
/// with its result: a replay finds it landed.
library;

import 'dart:async';

import 'package:draft_studio_server/src/capture/pending.dart';
import 'package:draft_studio_server/src/capture/routes.dart' as routes;
import 'package:draft_studio_server/src/capture/service.dart';
import 'package:draft_studio_server/src/held.dart';
import 'package:draft_studio_server/src/heldapi.dart';
import 'package:draft_studio_server/src/jobs.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/shots.dart';
import 'package:draft_studio_server/src/storebase.dart';

/// The job ops this module owns.
const ops = ['grant', 'deny', 'retry'];

/// What these jobs need of the server's `Api`.
abstract interface class HeldHost {
  /// The server's one capture service.
  CaptureService get captures;

  /// The job files; null when the server keeps none.
  Jobs? get jobs;

  /// The capture pipeline of this server.
  Shots shots();

  /// `POST /api/drafts/<id>/held` with [body], under the current job's id.
  Future<Json> held(String draftId, Json body);
}

// The requests whose decision is running, per capture service.
final _running = Expando<Set<String>>();

/// The capture re-run of a decision and the held answer's move (one unit: a job
/// covers both).
Future<Reply> decide(
  HeldHost api,
  String op,
  String rid,
  Object? body, {
  bool resume = false,
}) async {
  final captures = api.captures;
  final holds = HeldApi(api.shots());
  Future<Reply> redo() => op == 'grant'
      ? captures.grant(rid, body: body, resume: resume)
      : captures.deny(rid, resume: resume);
  final running = _running[captures] ??= {};
  // A second click: its refusal says nothing about the hold, which the first
  // one moves when it ends (else the image is lost and kuhy is asked again).
  if (!running.add(rid)) return await redo();
  try {
    final (status, out) = await redo();
    await holds.decided(rid, status, out);
    return (status, out);
  } on Object {
    // Never leave a granted request with a hold waiting on it.
    await holds.abandon(rid: rid);
    rethrow;
  } finally {
    running.remove(rid);
  }
}

/// The capture routes; a grant or deny runs as a job.
Future<(int, Object)> capture(
  HeldHost api,
  String method,
  String path,
  FutureOr<Object?> Function() body,
) async {
  final found = routes.decision(method, path);
  var draftId = '';
  if (found != null) {
    try {
      draftId = '${api.captures.pending.record(found.$2)['draftId']}';
    } on RequestNotFound {
      // Pruned: the route answers 404, the hold expires.
    }
  }
  if (found == null || draftId.isEmpty) {
    final (status, out) = await routes.handle(api.captures, method, path, body);
    if (found != null && out is Json) {
      await HeldApi(api.shots()).decided(found.$2, status, out);
    }
    return (status, out);
  }
  final (op, rid) = found;
  final data = op == 'grant' ? await body() : <String, Object?>{};
  Future<Reply> work() => decide(api, op, rid, data);
  final jobs = api.jobs;
  return await (jobs == null
      ? work()
      : jobs.run(op, draftId, {'rid': rid, 'body': data}, work));
}

/// Retries a hold's login/busy captures as a job; [window]: the login window
/// whose end asked for it.
Future<Json> retry(
  HeldHost api,
  String draftId,
  String hold, {
  String window = '',
}) {
  Future<Json> work() => api.held(draftId, {'retry': hold});
  final jobs = api.jobs;
  return jobs == null
      ? work()
      : jobs.run('retry', draftId, {'hold': hold, 'window': window}, work);
}

/// Runs a cut decision or retry again; null when it had landed.
Future<Reply?> replay(HeldHost api, Job job) async {
  if (job.op == 'retry') {
    final holds = HeldApi(api.shots());
    final hid = '${job.body['hold']}';
    // The hold may have been collected meanwhile.
    try {
      try {
        await holds.retry(job.draftId, hid, job: job.id);
      } on Object {
        await holds.abandon(draftId: job.draftId, hid: hid);
        rethrow;
      }
    } on HeldNotFound {
      return null;
    } on DraftNotFound {
      return null;
    }
    return null;
  }
  final rid = '${job.body['rid']}';
  if (HeldApi(api.shots()).holds.byRequest(rid) == null) return null;
  return await decide(api, job.op, rid, job.body['body'] ?? {}, resume: true);
}
