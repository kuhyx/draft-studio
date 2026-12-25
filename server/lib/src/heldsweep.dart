/// At boot: every held answer a restart left stuck is resumed, retried or ended
/// as a failed hold.
///
/// Run once by the new server, after the job replays started. A held record is
/// left alone when a replayed grant, deny or retry job owns it, or when it
/// waits
/// on kuhy (a pending permission card, a login). What no job owns is stuck, and
/// gets one of:
///
/// - its permission request was decided by a run nobody finished (the choice
///   kuhy made, a partial grant, is not on disk): the slot is asked again as a
///   new capture, so a fresh card shows and nothing is sent without a new
///   answer;
/// - a slot waiting on a busy profile, or asked again: the hold's retry job
///   (`heldjobs.dart`);
/// - every capture resolved but the answer not released: it is released now.
///
/// A job that fails for good drops what it waited on: the hold then shows as
/// failed.
library;

import 'package:draft_studio_server/src/capture/pending.dart';
import 'package:draft_studio_server/src/held.dart';
import 'package:draft_studio_server/src/heldjobs.dart' as heldjobs;
import 'package:draft_studio_server/src/jobs.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/log.dart';
import 'package:draft_studio_server/src/storebase.dart';

/// Looks at every held record once.
Future<void> sweep(heldjobs.HeldHost api) async {
  for (final rec in [...api.shots().held.allHeld()]) {
    try {
      await _unstick(api, rec['draftId']! as String, rec['id']! as String);
    } on HeldNotFound {
      continue;
    } on DraftNotFound {
      continue;
    } on Object catch (e, trace) {
      log.severe('held answer ${rec['id']}: sweep failed', e, trace);
    }
  }
}

/// A grant, deny or retry job is running on this record (a replay the new
/// server started).
bool _owned(Jobs? jobs, Json rec) {
  final rids = {
    for (final s in slotsOf(rec).values)
      if (s['rid'] case final String rid when rid.isNotEmpty) rid,
  };
  return (jobs?.running() ?? const <Job>[]).any(
    (j) =>
        heldjobs.ops.contains(j.op) &&
        (rids.contains(j.body['rid']) || j.body['hold'] == rec['id']),
  );
}

/// The request was granted or denied: its re-run was started by somebody.
bool _decided(heldjobs.HeldHost api, String rid) {
  try {
    final status = api.captures.pending.record(rid)['status'];
    return status == grantedStatus || status == deniedStatus;
  } on RequestNotFound {
    return false;
  }
}

Future<void> _unstick(heldjobs.HeldHost api, String draftId, String hid) async {
  final shots = api.shots();
  final retry = await shots.held.lock.run(() {
    final rec = shots.held.get(draftId, hid);
    if (rec['status'] != held || _owned(api.jobs, rec)) return false;
    final cut = [
      for (final s in slotsOf(rec).values)
        if (s['state'] == 'pending' && _decided(api, s['rid']! as String)) s,
    ];
    for (final slot in cut) {
      slot.addAll({'state': 'new', 'rid': null});
    }
    if (cut.isNotEmpty) shots.held.put(rec);
    final again = slotsOf(rec).values
        .any((s) => s['state'] == 'busy' || s['state'] == 'new');
    if (!again && !shots.holds(rec)) shots.release(rec);
    return again;
  });
  if (retry) await heldjobs.retry(api, draftId, hid);
}
