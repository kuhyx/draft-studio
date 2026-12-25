/// Held answers: a proposal or first draft waiting for its screenshots, stored
/// next to its draft.
///
/// `<data dir>/drafts/<draft id>/held/<16 hex>.json`, one record per answer:
///
///     {"id", "draftId", "kind": "proposal" | "draft",
///      "status": "held" | "released", "created",
///      "ask": {what the answer was for}, "answer": {"text", "subject"},
///      "kuhy": kuhy's own text (the strip_invented allowlist),
///      "sources": URL allowlist,
///      "shots": {key: slot}, "walks": {walk id: [key, ...]},  (walks.dart;
///                                              absent in old records)
///      "stripped": [...], "dropped": [...], "result": {...} | null}
///     slot = {"shot": Claude's capture,
///             "state": "pending" | "login" | "busy" | "done" | "dropped",
///             "rid": capture request id | null,
///             "origin": login origin | null,
///             "md": image markdown | null, "reason": drop code | null,
///             "fixes": n}
///
/// Records are released in place (status "released", `result` filled) and
/// removed once the client collects them.
library;

import 'dart:io';

import 'package:draft_studio_server/src/atomic.dart';
import 'package:draft_studio_server/src/clock.dart';
import 'package:draft_studio_server/src/errors.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/lock.dart';
import 'package:draft_studio_server/src/store.dart';
import 'package:path/path.dart' as p;

final _idRe = RegExp(r'^[a-f0-9]{16}$');

/// The status of a record still waiting.
const held = 'held';

/// The status of a record whose answer is out.
const released = 'released';

/// The slot states a record waits on.
const waiting = ['pending', 'login', 'busy'];

/// No held answer with that id for that draft.
class HeldNotFound extends KeyError {
  /// Nothing held has that id.
  new(super.message);
}

/// The slots of a record by marker key.
Map<String, Json> slotsOf(Json rec) =>
    (rec['shots']! as Map).cast<String, Json>();

// One lock for every HeldStore of a store: each request builds its own, and a
// poll must not write over a retry. Per store, so a restarted server never
// waits on a run the old one left cut.
final _locks = Expando<Lock>();

/// The records under each draft's `held/` folder.
///
/// Every method is synchronous, so a read and the write after it cannot be
/// split unless a caller waits between them: then it reads again.
class HeldStore {
  /// The records of the drafts in [store].
  new(this.store);

  /// The drafts.
  final Store store;

  /// Held around every change to a held answer that waits on something.
  Lock get lock => _locks[store] ??= Lock();

  String _dir(String draftId) =>
      p.join(store.dir(draftId), 'held'); // DraftNotFound for a bad id

  String _path(String draftId, String hid) {
    final path = p.join(_dir(draftId), '$hid.json');
    if (!_idRe.hasMatch(hid) || !File(path).existsSync()) {
      throw HeldNotFound(hid);
    }
    return path;
  }

  static Json _read(String path) => readJson(path)! as Json;

  static Iterable<String> _files(String folder) sync* {
    final dir = Directory(folder);
    if (!dir.existsSync()) return;
    for (final entry in dir.listSync()) {
      if (entry is File && entry.path.endsWith('.json')) yield entry.path;
    }
  }

  /// Stores a new held record (id, created and status filled in).
  Json create(Json rec) {
    final made = <String, Object?>{
      ...rec,
      'id': tokenHex(8),
      'status': held,
      'created': now(),
    }..putIfAbsent('result', () => null);
    put(made);
    return made;
  }

  /// Writes a record atomically; open tabs hear of it (the change feed) only
  /// when it changed.
  void put(Json rec) {
    final draftId = rec['draftId']! as String;
    final folder = _dir(draftId);
    if (!Directory(folder).existsSync()) {
      Directory(folder).createSync();
      Process.runSync('chmod', ['700', folder]);
    }
    final body = encodePretty(rec);
    final target = File(p.join(folder, '${rec['id']}.json'));
    if (target.existsSync() && target.readAsStringSync() == body) return;
    writeText(target.path, body);
    store.feed.bump(draftId);
  }

  /// One record, or [HeldNotFound].
  Json get(String draftId, String hid) => _read(_path(draftId, hid));

  /// The draft's records, oldest first.
  List<Json> list(String draftId) => [
    for (final path in _files(_dir(draftId))) _read(path),
  ]..sort((a, b) => (a['created']! as num).compareTo(b['created']! as num));

  /// Deletes a collected record.
  void remove(String draftId, String hid) =>
      File(_path(draftId, hid)).deleteSync();

  /// Every record still held, in any draft (to find the one a capture request
  /// belongs to).
  Iterable<Json> allHeld() sync* {
    final drafts = Directory(p.join(store.root, 'drafts'));
    for (final entry in drafts.listSync()) {
      for (final path in _files(p.join(entry.path, 'held'))) {
        final rec = _read(path);
        if (rec['status'] == held) yield rec;
      }
    }
  }

  /// The permission request ids held answers wait on (their records must
  /// outlive a restart).
  Set<String> waitingRequests() => {
    for (final rec in allHeld())
      for (final slot in slotsOf(rec).values)
        if (slot case {'state': 'pending', 'rid': final String rid}
            when rid.isNotEmpty)
          rid,
  };

  /// The record the answer of job [jobId] made (a replay finds it instead of
  /// making another).
  Json? byJob(String draftId, String jobId) {
    for (final rec in list(draftId)) {
      if (rec['job'] == jobId) return rec;
    }
    return null;
  }

  /// The record and shot key of the held slot waiting on capture request [rid].
  (Json, String)? byRequest(String rid) {
    for (final rec in allHeld()) {
      for (final MapEntry(:key, value: slot) in slotsOf(rec).entries) {
        if (slot['state'] == 'pending' && slot['rid'] == rid) return (rec, key);
      }
    }
    return null;
  }
}
