/// Held answers after the fact: grants, denials, retries, expiry, and the
/// client's collection.
///
/// Shapes (also in `docs/claude-shots.md`):
///
/// - `GET /api/drafts/<id>/held`: 200 `{"held": [...], "released": [...]}`
/// - `POST /api/drafts/<id>/held` `{"retry": "<held id>"}`: re-run its
///   login/busy captures (failed: all); 200 with the new listing
/// - `POST ...` `{"collect": ["<held id>", ...]}`: forget released ones (and
///   failed holds); 200 `{"collected": n}`
/// - `POST /api/drafts/<id>/held/<hid>/login`: see `loginapi.dart`
library;

import 'package:draft_studio_server/src/capture/pending.dart';
import 'package:draft_studio_server/src/capture/private.dart';
import 'package:draft_studio_server/src/clock.dart';
import 'package:draft_studio_server/src/errors.dart';
import 'package:draft_studio_server/src/held.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/proposals.dart' as proposals;
import 'package:draft_studio_server/src/shotout.dart';
import 'package:draft_studio_server/src/shots.dart';
import 'package:draft_studio_server/src/walks.dart';

/// The POST body names no known action.
class BadHeld extends ValueError {
  /// Wrong in [message].
  const new([super.message]);
}

/// The errors of a grant that did not spend it.
const _unspent = ['not-pending', 'not-blocked', 'bad-allow'];

/// How many retry job ids a record remembers.
const _retriedKept = 8;

Json _releasedView(Json rec) {
  final view = <String, Object?>{
    'id': rec['id'],
    'kind': rec['kind'],
    ...(rec['result']! as Map).cast<String, Object?>(),
  };
  if (rec['kind'] == 'proposal') {
    final ask = rec['ask']! as Map;
    view['span'] = proposals.cut(
      ask['text']! as String,
      ask['from']! as int,
      ask['to']! as int,
    );
    view['previous'] = ask['previous'];
  }
  return view;
}

/// Every change to a held answer runs under the held store's lock.
class HeldApi {
  /// The held answers of [shots].
  new(this.shots) : holds = shots.held;

  /// Runs the captures again.
  final Shots shots;

  /// The records.
  final HeldStore holds;

  void _after(Json rec) {
    if (shots.holds(rec)) {
      holds.put(rec);
    } else {
      shots.release(rec);
    }
  }

  /// Hook after `POST /api/captures/<rid>/grant|deny` answered
  /// ([status], [body]).
  ///
  /// A deny re-runs the capture like a grant does (the refusal stays blocked,
  /// the shot is taken), so both move the slot the same way; neither drops the
  /// image line.
  Future<void> decided(String rid, int status, Json body) =>
      holds.lock.run(() async {
        final found = holds.byRequest(rid);
        if (found == null) return;
        final (rec, key) = found;
        final code = body['error'];
        if (_unspent.contains(code) ||
            (code == 'profile-busy' && _status(rid) == 'pending')) {
          return; // the grant was not spent: the slot waits on the same request
        }
        if (status == 404) {
          dropSlot(slotsOf(rec)[key]!, 'expired');
        } else if (await shots.settle(rec, key, status, body)) {
          await shots.run(rec, key);
        }
        _after(rec);
      });

  /// The capture request's status; "expired" once it was pruned.
  String _status(String rid) {
    try {
      return '${shots.captures.pending.record(rid)['status']}';
    } on RequestNotFound {
      return 'expired';
    }
  }

  /// Drops the slots whose request was pruned, and everything too old.
  void _expire(Json rec, double time) {
    final old = time - (rec['created']! as num) > maxAgeS;
    for (final slot in slotsOf(rec).values) {
      if (!waiting.contains(slot['state'])) continue;
      if (old ||
          (slot['state'] == 'pending' &&
              _status(slot['rid']! as String) == 'expired')) {
        dropSlot(slot, 'expired');
      }
    }
    _after(rec);
  }

  /// `GET /api/drafts/<id>/held`.
  Future<Json> listing(String draftId) async {
    final recs = await holds.lock.run(() {
      final time = now();
      for (final rec in holds.list(draftId)) {
        if (rec['status'] == held) _expire(rec, time);
      }
      return holds.list(draftId);
    });
    return {
      'held': [
        for (final r in recs)
          if (r['status'] == held) shots.heldView(r),
      ],
      'released': [
        for (final r in recs)
          if (r['status'] == released) _releasedView(r),
      ],
    };
  }

  /// `POST /api/drafts/<id>/held`: `{"retry": id}` or `{"collect": [ids]}`
  /// ([job]: the retry's job id).
  Future<Json> post(String draftId, Json body, {String job = ''}) async {
    if (body['retry'] case final String hid) {
      await retry(draftId, hid, job: job);
      return await listing(draftId);
    }
    if (body['collect'] case final List<Object?> ids
        when ids.every((i) => i is String)) {
      return {'collected': await collect(draftId, ids.cast<String>())};
    }
    throw const BadHeld('body');
  }

  /// Re-runs the captures that waited on a login or a busy profile (after kuhy
  /// logged in).
  ///
  /// [job]: the retry job's id. It is written into the record with the retry's
  /// result, so a replay of that job after a restart finds it landed and runs
  /// nothing (one retry, never two).
  Future<void> retry(String draftId, String hid, {String job = ''}) =>
      holds.lock.run(() async {
        final rec = holds.get(draftId, hid);
        final retried = rec['retried'] as List? ?? const [];
        if (rec['status'] != held ||
            (job.isNotEmpty && retried.contains(job))) {
          return;
        }
        if (job.isNotEmpty) {
          final all = [...retried, job];
          rec['retried'] = all.sublist(
            all.length > _retriedKept ? all.length - _retriedKept : 0,
          );
        }
        // Counted even when the retry fails the same way (login window closed
        // while logged out): the permission card's login spinner waits for the
        // hold to change.
        rec['tries'] = (rec['tries'] as int? ?? 0) + 1;
        final slots = slotsOf(rec);
        if (failed(rec)) {
          // Every shot dropped: run them all again from the start.
          for (final slot in slots.values) {
            if (slot['state'] == 'dropped') {
              slot.addAll({'state': 'new', 'reason': null, 'fixes': 0});
            }
          }
        }
        final ran = <String>{};
        for (final MapEntry(:key, value: slot) in slots.entries) {
          if (const ['login', 'busy', 'new'].contains(slot['state']) &&
              !ran.contains(key)) {
            ran.addAll(unit(rec, key)); // a walk runs once for all its slots
            await shots.run(rec, key);
          }
        }
        _after(rec);
      });

  /// A job on a hold failed for good: what it waited on is dropped ("failed").
  ///
  /// The hold then shows as failed (or lands partial) instead of waiting for
  /// ever. [rid]: the decision of that permission request; else
  /// [draftId]/[hid]: the hold's retry.
  Future<void> abandon({
    String rid = '',
    String draftId = '',
    String hid = '',
  }) => holds.lock.run(() {
    var states = const ['login', 'busy', 'new'];
    final Json rec;
    final Iterable<String> keys;
    if (rid.isNotEmpty) {
      final found = holds.byRequest(rid);
      if (found == null) return;
      rec = found.$1;
      keys = unit(rec, found.$2);
      states = const ['pending'];
    } else {
      rec = holds.get(draftId, hid);
      keys = slotsOf(rec).keys.toList();
    }
    if (rec['status'] != held) return;
    for (final k in keys) {
      final slot = slotsOf(rec)[k]!;
      if (states.contains(slot['state'])) dropSlot(slot, 'failed');
    }
    _after(rec);
  });

  /// Forgets released answers the client has shown; held ones stay.
  Future<int> collect(String draftId, List<String> ids) => holds.lock.run(() {
    var n = 0;
    for (final hid in ids.toSet()) {
      final Json rec;
      try {
        rec = holds.get(draftId, hid);
      } on HeldNotFound {
        continue;
      }
      // A failed hold is dismissed the same way.
      if (rec['status'] == released || failed(rec)) {
        holds.remove(draftId, hid);
        n++;
      }
    }
    return n;
  });
}
