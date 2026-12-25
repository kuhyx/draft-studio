/// Permission requests: a refused step waits here until kuhy grants or denies
/// it.
///
/// One JSON record plus one PNG (the screen with the refused target outlined)
/// per request, under `<data dir>/captures/`, never in the repo. A record is
/// decided once, and every allowance it holds is spent by exactly one re-run
/// (the one exception is in reuse.dart):
///
/// - grants for steps before the refused one were used on the run that stopped:
///   they are dropped;
/// - grants for the refused step itself merge into the new `allow` (first the
///   click, then click plus its POST, one approval);
/// - grants for later steps never ran: they carry over in `grants`.
///
/// A denial only blocks, so it is kept for the whole run of the capture
/// (`denials`, carried by every later record). Denying a request refusal keeps
/// its pairs failed; denying a refused click stops the capture at that step.
/// Either way the capture goes on to its screenshot, nothing is sent.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:draft_studio_server/src/atomic.dart';
import 'package:draft_studio_server/src/capture/partial.dart' as partial;
import 'package:draft_studio_server/src/capture/private.dart';
import 'package:draft_studio_server/src/capture/spec.dart';
import 'package:draft_studio_server/src/capture/volatile.dart';
import 'package:draft_studio_server/src/clock.dart';
import 'package:draft_studio_server/src/errors.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:path/path.dart' as p;

final _id = RegExp(r'^[a-f0-9]{16}$');

/// A record waiting for kuhy.
const pendingStatus = 'pending';

/// A record kuhy granted.
const grantedStatus = 'granted';

/// A record kuhy denied.
const deniedStatus = 'denied';

/// Refusals whose click ran: kuhy denies what the click sent, not the click.
const clickRan = ['request', 'form-submit'];

/// What a re-run needs: the draft, the spec, every grant and every denial.
final class Claim {
  /// The re-run of one decision.
  const new({
    required this.draftId,
    required this.spec,
    required this.grants,
    required this.denials,
    this.allow,
    this.scope = '',
    this.sent = const [],
  });

  /// The draft.
  final String draftId;

  /// What to run.
  final Spec spec;

  /// Every grant so far.
  final List<Grant> grants;

  /// Every denial so far.
  final List<Denial> denials;

  /// What kuhy just granted (null for a deny), kept for the walk's re-runs.
  final Grant? allow;

  /// The walk: the id of its first request (reuse.dart).
  final String scope;

  /// Granted writes a run of this decision already sent: a resumed re-run must
  /// not send them again.
  final List<Request> sent;
}

/// No permission request with that id.
class RequestNotFound extends KeyError {
  /// The id asked for.
  const new([super.message]);
}

/// The request was already granted or denied.
class NotPending extends ValueError {
  /// The id asked for.
  const new([super.message]);
}

// Records from before denials had none.
List<Denial> _denials(Json rec) => [
  for (final d in rec['denials'] as List<Object?>? ?? const [])
    Denial.fromJson(d! as Json),
];

List<Request> _sent(Json rec) => partial.pairsOf(rec['sent'] ?? const []);

/// [announces] cut or padded with null to one entry per blocked pair.
List<Object?> _aligned(List<Object?> announces, int size) => [
  for (var i = 0; i < size; i++) announces.elementAtOrNull(i),
];

// Records from before walk scopes are their own walk.
String _scope(Json rec) => switch (rec['scope']) {
  final String scope when scope.isNotEmpty => scope,
  _ => rec['id']! as String,
};

List<List<String>> _lists(List<Request> pairs) => [
  for (final (method, url) in pairs) [method, url],
];

double _time() => (now() * 1000).round() / 1000;

/// Records in `<root>/captures/<id>.json`, screenshots in `<id>.png`.
///
/// Every method is synchronous: that is what keeps one grant to one decision
/// and one write.
class PendingStore {
  /// The store of the data dir [root].
  new(String root) : dir = p.join(root, 'captures');

  /// Where the records are.
  final String dir;

  String _path(String rid, [String ext = 'json']) {
    final path = p.join(dir, '$rid.$ext');
    if (!_id.hasMatch(rid) || !File(path).existsSync()) {
      throw RequestNotFound(rid);
    }
    return path;
  }

  Json _load(String rid) => jsonObject(File(_path(rid)).readAsStringSync());

  void _put(Json rec, {bool sync = false}) => writeText(
    p.join(dir, '${rec['id']}.json'),
    encodePretty(rec),
    sync: sync,
  );

  /// Stores a new pending request and returns its record ([scope]: its walk,
  /// else itself).
  ///
  /// [announces]: per [blocked] entry, the write a refused preflight announced,
  /// else null (aligned).
  Json create(
    String draftId,
    Spec spec, {
    required int step,
    required String reason,
    required String detail,
    required List<Request> blocked,
    required List<Grant> grants,
    required List<int> shot,
    List<Denial> denials = const [],
    String? scope,
    List<String?> announces = const [],
  }) {
    final rid = tokenHex(8);
    final (rows, marks) = partial.distinct(
      blocked,
      _aligned(announces, blocked.length),
    );
    final same = [
      for (final g in grants)
        if (g.step == step) g,
    ];
    final allow = Grant(
      step,
      click: reason != 'request' || same.any((g) => g.click),
      requests: [for (final g in same) ...g.requests, ...blocked],
    );
    final rec = <String, Object?>{
      'id': rid,
      'draftId': draftId,
      'spec': spec.toJson(),
      'step': step,
      'stepText': spec.steps[step].text,
      'reason': reason,
      'detail': detail,
      'allow': allow.toJson(),
      'grants': [
        for (final g in grants)
          if (g.step > step) g.toJson(),
      ],
      'denials': [for (final d in denials) d.toJson()],
      'scope': scope == null || scope.isEmpty ? rid : scope,
      // Each pair once; `allow` keeps every repeat.
      'blocked': _lists(rows),
      'announces': marks,
      'clicked': same.any((g) => g.click),
      'status': pendingStatus,
      'created': _time(),
      'shot': '/api/captures/$rid/shot',
    };
    ensurePrivate(dir);
    File(p.join(dir, '$rid.png')).writeAsBytesSync(shot);
    _put(rec);
    return rec;
  }

  /// One request in any status, or [RequestNotFound] (pruned or never made).
  Json record(String rid) => _load(rid);

  /// Open requests, oldest first.
  List<Json> listPending() {
    final folder = Directory(dir);
    final records = [
      if (folder.existsSync())
        for (final file in folder.listSync().whereType<File>())
          if (file.path.endsWith('.json') &&
              !p.basename(file.path).startsWith('.'))
            jsonObject(file.readAsStringSync()),
    ];
    // A card written before `announces` or the dedupe: unknown entries, each
    // pair once.
    for (final rec in records) {
      final rows = rec['blocked'] as List<Object?>? ?? const [];
      final (pairs, marks) = partial.distinct(
        rows,
        _aligned(rec['announces'] as List<Object?>? ?? const [], rows.length),
      );
      rec['blocked'] = _lists(pairs);
      rec['announces'] = marks;
    }
    return [
      for (final rec in records)
        if (rec['status'] == pendingStatus) rec,
    ]..sort((a, b) => (a['created']! as num).compareTo(b['created']! as num));
  }

  Json _decide(
    String rid,
    String status, {
    required bool resume,
    void Function(Json)? check,
  }) {
    final rec = _load(rid);
    // Decided by a run a restart cut: its re-run is still owed.
    if (resume && rec['status'] == status) return rec;
    if (rec['status'] != pendingStatus) throw NotPending(rid);
    // A refusal (partial.NotBlocked) leaves the request pending.
    check?.call(rec);
    rec['status'] = status;
    rec['decided'] = _time();
    _put(rec);
    return rec;
  }

  /// Marks granted (once) and returns what the re-run needs.
  ///
  /// [picked]: only these blocked requests; the rest of the card's blocked
  /// requests join the denials. Null grants the whole card. [resume]: the
  /// request may already be granted (by the run a restart cut): the same claim
  /// again, nothing written.
  Claim claim(String rid, {List<Request>? picked, bool resume = false}) {
    final rec = _decide(
      rid,
      grantedStatus,
      resume: resume,
      check: picked == null ? null : (r) => partial.split(r, picked),
    );
    var allow = Grant.fromJson(rec['allow']! as Json);
    final denials = _denials(rec);
    if (picked != null) {
      final (granted, denied) = partial.split(rec, picked);
      allow = granted;
      if (denied != null) denials.add(denied);
    }
    return Claim(
      draftId: rec['draftId']! as String,
      spec: parse(rec['spec']),
      grants: [
        for (final g in rec['grants']! as List<Object?>)
          Grant.fromJson(g! as Json),
        allow,
      ],
      denials: denials,
      allow: allow,
      scope: _scope(rec),
      sent: _sent(rec),
    );
  }

  /// Marks denied (once) and returns the re-run that keeps this refusal blocked
  /// ([resume]: see [claim]).
  ///
  /// Its grants are only the later steps' and a click kuhy had allowed before,
  /// never this refusal's own `allow`. A click never allowed stays refused.
  Claim deny(String rid, {bool resume = false}) {
    final rec = _decide(rid, deniedStatus, resume: resume);
    final step = rec['step']! as int;
    final allow = rec['allow']! as Json;
    return Claim(
      draftId: rec['draftId']! as String,
      spec: parse(rec['spec']),
      grants: [
        for (final g in rec['grants']! as List<Object?>)
          Grant.fromJson(g! as Json),
        if (rec['clicked'] == true) Grant(step, click: true),
      ],
      denials: [
        ..._denials(rec),
        Denial(
          step,
          click: !clickRan.contains(rec['reason']),
          requests: partial.pairsOf(rec['blocked'] ?? allow['requests']),
        ),
      ],
      scope: _scope(rec),
      sent: _sent(rec),
    );
  }

  /// A granted write of request [rid]'s run is about to leave: journal it,
  /// fsync'd (spent.dart). Throws when it cannot, so the write does not leave.
  void spend(String rid, Request request) {
    final rec = _load(rid);
    rec['sent'] = [
      ...rec['sent'] as List<Object?>? ?? const [],
      [request.$1, request.$2],
    ];
    _put(rec, sync: true);
  }

  /// The screenshot kuhy decides on.
  Uint8List shot(String rid) => File(_path(rid, 'png')).readAsBytesSync();
}
