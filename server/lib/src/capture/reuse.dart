/// A granted request, reused by every re-run of its own walk for 10 minutes
/// (kuhy, 2026-11-27).
///
/// A grant is spent by one re-run. Yet the walk runs again from the start when
/// a later card is decided and when Claude's fix runs it after a 422, and each
/// re-run would ask again for what kuhy had just allowed. So:
///
/// - a walk is the chain of permission requests one capture started: each
///   record
///   stores its `scope` (the first request's id);
/// - only exact (method, URL) pairs kuhy saw on a card, never a click allowance
///   or a submit; the guard lets them through only while it watches a click;
/// - only in the same draft, for [reuseS] seconds after that grant; a denial
///   wins and drops the walk's grant of that pair.
///
/// The body is not compared: the guard, the card and every grant name a request
/// by method and URL. The ledger lives in memory only: a restarted server asks
/// again (fail closed). A reused grant is never written into a new permission
/// record, so it cannot outlive its window.
library;

import 'package:draft_studio_server/src/capture/page.dart';
import 'package:draft_studio_server/src/capture/spec.dart';
import 'package:draft_studio_server/src/capture/volatile.dart';

/// How long a granted request is reused, in seconds.
const reuseS = 600.0;

/// What one walk may send again: request to until when.
class Entry {
  /// An empty entry of one draft.
  new(this.draftId);

  /// The draft the grant was made in.
  final String draftId;

  /// Request to the time its reuse ends.
  Map<Request, double> until = {};
}

/// Walk scope to [Entry].
class Ledger {
  /// A ledger on [clock] (seconds).
  new(this.clock);

  /// The time in seconds.
  final double Function() clock;

  final Map<String, Entry> _entries = {};

  /// kuhy granted a card of walk [scope]: keep the requests it allowed.
  void remember(String scope, String draftId, Grant allow) {
    final entry = _entries.putIfAbsent(scope, () => Entry(draftId));
    for (final request in allow.requests) {
      if (request.$1 != submit) entry.until[request] = clock() + reuseS;
    }
  }

  /// kuhy denied requests of walk [scope]: its kept grants of them are gone (a
  /// clear revives none).
  void deny(String scope, String draftId, Denial denial) {
    final entry = _entries[scope];
    if (entry != null && entry.draftId == draftId) {
      denial.requests.forEach(entry.until.remove);
    }
  }

  /// The kept requests walk [scope] may send again, one grant per click step.
  List<Grant> grants(
    String scope,
    String draftId,
    Spec spec,
    List<Denial> denials,
  ) {
    final now = clock();
    final denied = {for (final d in denials) ...d.requests};
    final entry = _entries[scope];
    if (entry == null || entry.draftId != draftId) return [];
    entry.until.removeWhere((_, until) => until <= now);
    final requests = [
      for (final r in entry.until.keys)
        if (!denied.contains(r)) r,
    ];
    if (requests.isEmpty) return [];
    return [
      for (final (i, step) in spec.plan().indexed)
        if (step.kind == 'click') Grant(i, click: false, requests: requests),
    ];
  }
}
