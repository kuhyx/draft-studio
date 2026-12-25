/// Capture orchestration: one capture at a time, refusals become permission
/// requests.
///
/// Each method returns (HTTP status, JSON body) so routes.dart stays plumbing.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:draft_studio_server/src/capture/browser.dart';
import 'package:draft_studio_server/src/capture/denials.dart';
import 'package:draft_studio_server/src/capture/errors.dart' as errors;
import 'package:draft_studio_server/src/capture/partial.dart' as partial;
import 'package:draft_studio_server/src/capture/pending.dart';
import 'package:draft_studio_server/src/capture/private.dart';
import 'package:draft_studio_server/src/capture/reuse.dart';
import 'package:draft_studio_server/src/capture/runner.dart' as runner;
import 'package:draft_studio_server/src/capture/spec.dart';
import 'package:draft_studio_server/src/capture/spent.dart' as spent;
import 'package:draft_studio_server/src/capture/volatile.dart';
import 'package:draft_studio_server/src/clock.dart';
import 'package:draft_studio_server/src/held.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/lock.dart';
import 'package:draft_studio_server/src/log.dart';
import 'package:draft_studio_server/src/store.dart';

/// (HTTP status, JSON body).
typedef Reply = (int, Json);

/// No such draft or request.
const Reply notFound = (404, {'error': 'not-found'});

/// The request was already decided.
const Reply notPending = (409, {'error': 'not-pending'});

/// A capture is running or the profile is held.
const Reply busy = (409, {'error': 'profile-busy'});

/// A resumed decision queues behind a running capture instead of losing its
/// run.
const resumeWaitS = 120.0;

/// One per server.
class CaptureService {
  /// Captures into [store]; [clock] times the reuse of grants.
  new(this.store, {Launcher? launcher, double Function() clock = monotonic})
    : pending = PendingStore(store.root),
      reuse = Ledger(clock),
      denied = Denials(store),
      launcher = launcher ?? Chromium(profileDir(store.root)) {
    ensurePrivate(profileDir(store.root));
    ensurePrivate(pending.dir);
    prune(pending.dir, keep: HeldStore(store).waitingRequests());
  }

  /// The drafts.
  final Store store;

  /// The permission requests.
  final PendingStore pending;

  /// The grants each walk may use again.
  final Ledger reuse;

  /// The denials kept per draft until cleared.
  final Denials denied;

  /// The browser.
  final Launcher launcher;

  final Lock _lock = Lock();

  /// Runs [work] as the only capture. A [wait] above zero queues behind a
  /// running one (draft studio's own Claude); kuhy's calls never wait.
  Future<Reply> _locked(
    Future<Reply> Function() work, [
    Duration wait = Duration.zero,
  ]) async {
    if (!_lock.locked) return await _lock.run(work);
    if (wait <= Duration.zero) return busy;
    final reply = Completer<Reply>();
    var started = false;
    final timer = Timer(wait, () {
      if (!started) reply.complete(busy);
    });
    unawaited(
      _lock.run(() async {
        timer.cancel();
        // Given up already: the decision is not claimed, nothing runs.
        if (reply.isCompleted) return;
        started = true;
        try {
          reply.complete(await work());
        } on Object catch (e, stack) {
          reply.completeError(e, stack);
        }
      }),
    );
    return await reply.future;
  }

  /// One run of walk [scope] (null: a new walk, scoped by its first card).
  ///
  /// The walk's kept grants and the draft's kept denials reach the runner only:
  /// a new permission record keeps kuhy's own, so a kept decision cannot
  /// outlive its window or a clear. [sent]: writes a cut run of this decision
  /// already sent: dropped from every grant and failed in this run only.
  Future<Reply> _run(
    String draftId,
    Spec spec,
    List<Grant> granted, {
    List<Denial> denials = const [],
    String? scope,
    List<Request> sent = const [],
  }) async {
    final grants = [for (final g in granted) spent.without(g, sent)];
    final kept = [
      ...denied.denial(draftId),
      if (sent.isNotEmpty) Denial(0, click: false, requests: sent),
    ];
    final reused = scope == null || scope.isEmpty
        ? const <Grant>[]
        : reuse.grants(scope, draftId, spec, [...denials, ...kept]);
    final List<(String, Uint8List)> pngs;
    try {
      pngs = await launcher.open(
        (page) => runner.runAll(
          page,
          spec,
          grants: [...grants, ...reused],
          denials: [...denials, ...kept],
        ),
      );
    } on errors.NeedsPermission catch (stop) {
      final record = pending.create(
        draftId,
        spec,
        step: stop.step,
        reason: stop.reason,
        detail: stop.detail,
        blocked: stop.blocked,
        announces: stop.announces,
        grants: grants,
        shot: stop.shot,
        denials: denials,
        scope: scope,
      );
      log.info(
        'capture ${spec.name}: step ${stop.step} needs permission '
        '(${stop.reason})',
      );
      return (409, <String, Object?>{'error': stop.code, 'request': record});
    } on errors.CaptureError catch (e) {
      log.warning('capture ${spec.name} failed: $e');
      return (
        e.status,
        <String, Object?>{
          'error': e.code,
          ...e.extra,
          ..._taken(draftId, spec, e),
        },
      );
    }
    final List<Json> shots;
    try {
      shots = [for (final (shot, png) in pngs) _store(draftId, shot, png)];
    } on AssetError catch (e) {
      return (
        e.code == 'too-large' ? 413 : 502,
        <String, Object?>{'error': e.code},
      );
    }
    // A walkthrough: every shot it reached, in order (a denied click ends it
    // early).
    if (spec.walk) return (200, <String, Object?>{'shots': shots});
    final first = shots.first;
    return (200, <String, Object?>{'asset': first['asset'], 'md': first['md']});
  }

  /// `{"shots": [...]}`: the shots a failed walk took before its failing step,
  /// stored (empty if none).
  Json _taken(String draftId, Spec spec, errors.CaptureError failure) {
    if (!spec.walk || failure.taken.isEmpty) return {};
    try {
      return {
        'shots': [
          for (final (shot, png) in failure.taken) _store(draftId, shot, png),
        ],
      };
    } on AssetError catch (e) {
      // The failure itself is still answered; those shots are lost.
      log.warning(
        'capture ${spec.name}: shots before the failure not kept: ${e.code}',
      );
      return {};
    }
  }

  Json _store(String draftId, String shot, Uint8List png) {
    final name = store.addAsset(draftId, '$shot.png', png);
    return {'name': shot, 'asset': name, 'md': '![](assets/$name)'};
  }

  /// `POST /api/drafts/<id>/capture` ([wait]: how long to queue behind a
  /// running capture).
  ///
  /// [follows]: a request id of the walk this run fixes: it runs in that walk.
  Future<Reply> capture(
    String draftId,
    Object? body, {
    Duration wait = Duration.zero,
    String? follows,
  }) async {
    store.get(draftId); // DraftNotFound: 404 before any browser starts
    final Spec spec;
    try {
      spec = parse(body);
    } on SpecError catch (e) {
      return (400, <String, Object?>{'error': 'bad-spec', 'detail': e.detail});
    }
    return await _locked(
      () => _run(draftId, spec, const [], scope: _scope(follows)),
      wait,
    );
  }

  /// The walk of request [follows] (null: no such request, or none named).
  String? _scope(String? follows) {
    if (follows == null || follows.isEmpty) return null;
    try {
      return switch (pending.record(follows)['scope']) {
        final String scope when scope.isNotEmpty => scope,
        _ => follows,
      };
    } on RequestNotFound {
      return null;
    }
  }

  /// Re-runs the capture of request [rid] as [claim] decides it.
  Future<Reply> _redo(
    String rid,
    Claim Function() claim, [
    Duration wait = Duration.zero,
  ]) => _locked(() async {
    // Keep the request for later rather than burn the decision.
    if (launcher.busy()) return busy;
    final Claim c;
    try {
      c = claim();
    } on RequestNotFound {
      return notFound;
    } on NotPending {
      return notPending;
    } on partial.NotBlocked {
      // Nothing was decided: the request stays pending.
      return (400, <String, Object?>{'error': 'not-blocked'});
    }
    final allow = c.allow;
    // A grant: every re-run of its walk may send these again.
    if (allow != null) {
      reuse.remember(c.scope, c.draftId, spent.without(allow, c.sent));
      // Before the run: a denial would win.
      denied.lift(c.draftId, allow.requests);
    }
    // A denial: every later run keeps it failed.
    for (final denial in _newDenials(rid, c.denials)) {
      reuse.deny(c.scope, c.draftId, denial);
      // A denied click is not kept (a fix run may move its step).
      if (!denial.click) {
        denied.add(c.draftId, denial.requests, allow?.requests ?? const []);
      }
    }
    // One grant, one send.
    return await spent.journaling(
      (request) => pending.spend(rid, request),
      () => _run(
        c.draftId,
        c.spec,
        c.grants,
        denials: c.denials,
        scope: c.scope,
        sent: c.sent,
      ),
    );
  }, wait);

  /// The denials this decision added: the card's own were kept when they were
  /// made.
  List<Denial> _newDenials(String rid, List<Denial> denials) {
    final old = {
      for (final d in pending.record(rid)['denials'] as List<Object?>? ?? [])
        encode(Denial.fromJson(d! as Json).toJson()),
    };
    return [
      for (final d in denials)
        if (!old.contains(encode(d.toJson()))) d,
    ];
  }

  /// `POST /api/captures/<id>/grant`: re-run with that step allowed (and its
  /// walk's re-runs).
  ///
  /// [body] `{"allow": [[method, url], ...]}` allows only those blocked
  /// requests. [resume]: the request may be granted already by a run a restart
  /// cut: run it again.
  Future<Reply> grant(String rid, {Object? body, bool resume = false}) async {
    final List<Request>? picked;
    try {
      picked = partial.parse(body);
    } on partial.BadAllow {
      return (400, <String, Object?>{'error': 'bad-allow'});
    }
    return await _redo(
      rid,
      () => pending.claim(rid, picked: picked, resume: resume),
      _wait(resume),
    );
  }

  /// `POST /api/captures/<id>/deny`: re-run with that refusal kept blocked,
  /// shot anyway.
  Future<Reply> deny(String rid, {bool resume = false}) =>
      _redo(rid, () => pending.deny(rid, resume: resume), _wait(resume));

  Duration _wait(bool resume) =>
      resume ? Duration(seconds: resumeWaitS.round()) : Duration.zero;

  /// `GET /api/drafts/<id>/denials`; never waits on a running capture.
  Reply listDenials(String draftId) {
    try {
      return (200, denied.listing(draftId));
    } on DraftNotFound {
      return notFound;
    }
  }

  /// `POST /api/drafts/<id>/denials {"clear": ...}`: the listing after it.
  Reply clearDenials(String draftId, Object? body) {
    try {
      return (200, denied.clear(draftId, body));
    } on DraftNotFound {
      return notFound;
    } on BadClear {
      return (400, <String, Object?>{'error': 'bad-clear'});
    }
  }

  /// `GET /api/captures/pending`.
  Reply listPending() =>
      (200, <String, Object?>{'requests': pending.listPending()});

  /// `GET /api/captures/<id>/shot`: the PNG kuhy decides on, or [notFound].
  (int, Object) shot(String rid) {
    try {
      return (200, pending.shot(rid));
    } on RequestNotFound {
      return notFound;
    }
  }
}
