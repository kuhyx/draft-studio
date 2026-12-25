/// One capture run over a [Page]: open the URL, run the steps under the policy,
/// outline, screenshot.
///
/// Every refusal stops the run with NeedsPermission carrying a screenshot of
/// the refused target outlined, so kuhy sees what he is asked about. A
/// walkthrough (spec.dart) shoots at each shot step, all in this one run; a
/// fresh shot runs in a logged-out context ([Page.fresh]) and skips the login
/// check. A type step is a click on a form field that then types: refused
/// ("input") until kuhy grants it, never into a password field, denied like a
/// click.
library;

import 'dart:typed_data';

import 'package:draft_studio_server/src/capture/already.dart' as already;
import 'package:draft_studio_server/src/capture/errors.dart' as errors;
import 'package:draft_studio_server/src/capture/lookup.dart';
import 'package:draft_studio_server/src/capture/page.dart';
import 'package:draft_studio_server/src/capture/policy.dart' as policy;
import 'package:draft_studio_server/src/capture/policy.dart' show Target;
import 'package:draft_studio_server/src/capture/spec.dart';
import 'package:draft_studio_server/src/capture/volatile.dart';

/// The time a single-page app gets to leave its login route before the login is
/// asked for.
const loginSettle = Duration(seconds: 5);

typedef _Shots = List<(String, Uint8List)>;

Future<void> _checkLogin(Page page, Spec spec) async {
  final url = await page.url();
  if (policy.isLoginPage(url, await page.hasPassword()) &&
      !await page.leavesLogin(loginSettle)) {
    throw errors.LoginRequired(policy.origin(url), spec.url);
  }
}

Future<Never> _refuse(
  Page page,
  int step,
  Target target,
  String reason,
  String detail,
  List<Request> blocked,
) async {
  // What is left after the denials: stays index-aligned.
  final marks = blocked.isEmpty ? const <Request, String>{} : page.announced();
  final announces = [
    for (final b in blocked)
      if (b.$1 == 'OPTIONS') marks[b] else null,
  ];
  await page.highlight(target);
  final shot = await page.screenshot();
  await page.clear();
  throw errors.NeedsPermission(
    step,
    reason,
    detail,
    blocked,
    shot,
    announces: announces,
  );
}

/// Clicks (types [typed] into) the step's target; returns the refused target
/// when kuhy denied this very step (nothing done).
Future<Target?> _click(
  Page page,
  int step,
  Aim aim,
  List<Grant> grants,
  List<Denial> denials, {
  String? typed,
}) async {
  final target = await one(page, step, aim);
  if (typed != null && (target.secret || !target.field)) {
    throw errors.NotTypable(
      step,
      aim.label(),
      target.secret ? 'secret' : 'not-a-field',
    );
  }
  final clickOk = grants.any((g) => g.click);
  // But for per-run URL tokens (volatile.dart).
  final denied = {
    for (final d in denials)
      for (final r in d.requests) shape(r),
  };
  // A denial wins.
  final allowed = [
    for (final g in grants)
      for (final r in g.requests)
        if (r.$1 != submit && !denied.contains(shape(r))) r,
  ];
  final refused = policy.refusal(target);
  if (refused != null && !clickOk) {
    if (denials.any((d) => d.step == step && d.click)) return target;
    await _refuse(page, step, target, refused.reason, refused.detail, []);
  }
  // A denied request is never allowed, so the page fails it again; it just no
  // longer stops the run.
  final sent = typed != null
      ? await page.type(target, typed, allowed: allowed)
      : await page.click(target, allowSubmit: clickOk, allowed: allowed);
  final blocked = [
    for (final b in sent)
      if (!denied.contains(shape(b))) b,
  ];
  if (blocked.isNotEmpty) {
    final submits = [
      for (final b in blocked)
        if (b.$1 == submit) b,
    ];
    final (method, url) = (submits.isEmpty ? blocked : submits).first;
    final reason = submits.isEmpty ? 'request' : 'form-submit';
    await _refuse(page, step, target, reason, '$method $url', blocked);
  }
  return null;
}

List<Grant> _forStep(List<Grant> grants, int index) => [
  for (final g in grants)
    if (g.step == index) g,
];

/// [_click], except that a missing target whose goal is already reached
/// (already.dart) is no click.
Future<Target?> _clicked(
  Page page,
  List<Step> plan,
  int index,
  List<Grant> grants,
  List<Denial> denials,
) async {
  try {
    return await _click(
      page,
      index,
      plan[index].target,
      _forStep(grants, index),
      denials,
    );
  } on errors.NoTarget {
    if (await already.reached(page, plan, index)) return null;
    rethrow;
  }
}

Future<Uint8List> _outlined(Page page, Target? target) async {
  if (target != null) await page.highlight(target);
  final png = await page.screenshot();
  await page.clear();
  return png;
}

/// The shot with its marks drawn: each aim resolved first, so a missing one
/// fails before any drawing.
Future<Uint8List> _marked(Page page, int? where, Step shot) async {
  if (shot.marks.isEmpty) {
    final aim = shot.aim;
    return await _outlined(
      page,
      aim == null ? null : await one(page, where, aim),
    );
  }
  await page.mark([
    for (final m in shot.marks) (await one(page, where, m.aim), m),
  ]);
  final png = await page.screenshot();
  await page.clear();
  return png;
}

Future<Uint8List> _shoot(Page page, int? where, Step shot) async {
  final url = shot.url;
  if (shot.fresh && url != null && url.isNotEmpty) {
    return await page.fresh(() async {
      await page.goto(url);
      return await _marked(page, where, shot);
    });
  }
  return await _marked(page, where, shot);
}

/// Shots of the login page itself (kuhy, 2026-11-27: step 1 of his guide is a
/// screenshot of it).
///
/// A spec that opens on a login URL and starts with shot steps aims at that
/// page: landing on it is the target, not a need to log in. Such shots run
/// logged out, before the session tab opens anything. Each is added to [shots]
/// as it is taken, so a later one that fails keeps the earlier.
Future<void> _loginShots(
  Page page,
  Spec spec,
  List<Step> plan,
  _Shots shots,
) async {
  if (!policy.isLoginUrl(spec.url)) return;
  for (final (i, s) in plan.takeWhile((s) => s.kind == 'shot').indexed) {
    final url = s.url;
    final loggedOut = Step(
      s.kind,
      s.text,
      aim: s.aim,
      fresh: true,
      url: url == null || url.isEmpty ? spec.url : url,
      lands: s.lands,
      typed: s.typed,
      marks: s.marks,
    );
    shots.add((s.text, await _shoot(page, spec.walk ? i : null, loggedOut)));
  }
}

/// (the URL the session tab opens, whether it is the first step's own goto).
///
/// A login URL is where a walk's logged-out shot aims, never where the session
/// starts: a panel that keeps its login in the browser shows that route for a
/// moment before it redirects. The session opens on the first step's goto, else
/// on the origin root.
(String, bool) _opening(Spec spec, List<Step> rest) {
  if (!policy.isLoginUrl(spec.url)) return (spec.url, false);
  if (rest.isNotEmpty && rest.first.kind == 'goto') {
    return (rest.first.text, true);
  }
  return ('${policy.origin(spec.url)}/', false);
}

/// (shot name, PNG) for every shot step in order, or a named CaptureError.
///
/// A denied click ends the run there: the next session shot is the page before
/// that click, its target outlined, and later steps are skipped. A spec without
/// shot steps has one implicit shot, whose highlight errors keep step null.
/// Leading shots of a login URL run first, logged out; a login page the session
/// lands on for any other step, and does not leave on its own within
/// [loginSettle], is login-required.
Future<List<(String, Uint8List)>> runAll(
  Page page,
  Spec spec, {
  List<Grant> grants = const [],
  List<Denial> denials = const [],
}) async {
  final shots = <(String, Uint8List)>[];
  try {
    await _walk(page, spec, grants, denials, shots);
    return shots;
  } on errors.CaptureError catch (e) {
    // A failed walk keeps what it took before the failing step.
    e.taken = [...shots];
    rethrow;
  }
}

/// [runAll]'s steps; every shot is added to [shots] as it is taken.
Future<void> _walk(
  Page page,
  Spec spec,
  List<Grant> grants,
  List<Denial> denials,
  _Shots shots,
) async {
  final plan = spec.plan();
  if (spec.device != 'desktop') await page.emulate(spec.device);
  await _loginShots(page, spec, plan, shots);
  if (shots.length == plan.length) return;
  final (opening, consumed) = _opening(spec, plan.sublist(shots.length));
  // Steps already done: the logged-out shots, the opening goto.
  final skip = shots.length + (consumed ? 1 : 0);
  await page.goto(opening);
  await _checkLogin(page, spec);
  for (final (index, step) in plan.indexed.skip(skip)) {
    if (step.kind == 'shot') {
      final png = await _shoot(page, spec.walk ? index : null, step);
      shots.add((step.text, png));
      continue;
    }
    if (step.kind == 'wait') {
      if (!await page.waitFor(step.text)) {
        throw errors.NoTarget(index, step.text, await page.labels());
      }
    } else if (step.kind == 'goto') {
      await page.goto(step.text);
    } else {
      final denied = step.kind == 'type'
          ? await _click(
              page,
              index,
              step.target,
              _forStep(grants, index),
              denials,
              typed: step.typed,
            )
          : await _clicked(page, plan, index, grants, denials);
      if (denied != null) {
        final later = plan
            .skip(index + 1)
            .where((s) => s.kind == 'shot' && !s.fresh)
            .firstOrNull;
        if (later != null) {
          shots.add((later.text, await _outlined(page, denied)));
        }
        return;
      }
    }
    await _checkLogin(page, spec);
  }
}

/// The one PNG of a spec without shot steps (see [runAll]).
Future<Uint8List> run(
  Page page,
  Spec spec, {
  List<Grant> grants = const [],
  List<Denial> denials = const [],
}) async =>
    (await runAll(page, spec, grants: grants, denials: denials)).first.$2;
