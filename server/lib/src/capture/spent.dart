/// One grant, one write (kuhy, 2026-11-27): a granted write leaves chromium at
/// most once per grant.
///
/// A grant or deny re-runs its capture as a job (heldjobs.dart). A restart can
/// cut that run after a granted write already left (the POST reached the site,
/// the shot was never taken); the next server replays the decision. Without a
/// record of the send it would send that write a second time.
///
/// So while a decision's run is under way ([journaling], set by service.dart
/// around the run of request `rid`), the guard calls [note] for each granted
/// write right before Fetch.continueRequest, and the hook appends the (method,
/// URL) pair to the request's record, fsync'd (PendingStore.spend). A record
/// that cannot be written fails the request instead (guard.dart,
/// Unjournaled): nothing leaves unjournaled.
///
/// A resumed claim hands the journaled pairs back (`Claim.sent`). The replay
/// treats them as consumed: they are dropped from every grant ([without]) and
/// from what reuse.dart keeps for the walk, and the runner gets them as a
/// requests-only denial for this run only, so the page's new try is failed with
/// no card and the shots are still taken. A walk that cannot go on without that
/// write (its next aim is gone) fails as usual: the hold shows as failed with
/// retry and dismiss, and kuhy is asked again.
///
/// Pairs, not single requests, are journaled: a pair granted for two clicks and
/// sent by one is not sent by the replay at all. That is fail closed: fewer
/// sends than granted, never more.
///
/// The hook is a [Zone] value: CDP events are dispatched by the capture's own
/// calls (cdp.dart), so the guard, built per browser in arm.dart, needs no
/// knowledge of grants or jobs.
library;

import 'dart:async';

import 'package:draft_studio_server/src/capture/spec.dart';
import 'package:draft_studio_server/src/capture/volatile.dart';

/// Writes one send down durably; synchronous, and throws when it cannot.
typedef Journal = void Function(Request request);

final _journal = Object();

/// Runs [body] so that every granted write the guard lets through is passed to
/// [journal] first.
T journaling<T>(Journal journal, T Function() body) =>
    runZoned(body, zoneValues: {_journal: journal});

/// The guard is about to let [request] leave: journal it (outside a decision's
/// run, nothing to do).
void note(Request request) =>
    (Zone.current[_journal] as Journal?)?.call(request);

/// [grant] minus the pairs already sent under it.
G without<G extends Grant>(G grant, Iterable<Request> sent) {
  // The journal holds what left, maybe with new per-run tokens.
  final done = {for (final r in sent) shape(r)};
  if (!grant.requests.any((r) => done.contains(shape(r)))) return grant;
  final left = [
    for (final r in grant.requests)
      if (!done.contains(shape(r))) r,
  ];
  final copy = grant is Denial
      ? Denial(grant.step, click: grant.click, requests: left)
      : Grant(grant.step, click: grant.click, requests: left);
  return copy as G;
}
