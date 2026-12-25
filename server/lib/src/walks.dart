/// Walkthroughs: Claude's captures sharing a `walk` id run as ONE capture (one
/// browser run).
///
/// kuhy (2026-11-27): the tool reproduces his screenshot walkthrough by itself.
/// One run means a permission (the "Zaloguj jako" POST on the cyber_Folks
/// shares page) is asked and granted once for every shot after it. Captures of
/// a walk, in the answer's order, become one capture spec:
///
///     each capture's own steps (the clicks since the previous shot), then
///     {"shot": {"name": key, "highlight": aim}}            a `fresh` capture:
///     {"shot": {"name": key, "highlight": ..., "fresh": true, "url": url}}
///
/// The spec opens the one `url` every other capture of the walk repeats; a
/// fresh capture takes no steps. A walk breaking either rule, or holding one
/// malformed capture, drops whole: later shots depend on the clicks of earlier
/// ones, so a partial walk would show the wrong pages. A stepless capture of a
/// login URL shoots logged out even when Claude did not flag it `fresh` (and is
/// no second start). A held record without `walks` (made before walkthroughs)
/// holds only standalone captures.
library;

import 'package:draft_studio_server/src/capture/policy.dart' as policy;
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/shotaim.dart';
import 'package:draft_studio_server/src/shotreq.dart';

final _space = RegExp(r'\s+');

/// The keys that run together with [key]: its walk, in order, or itself.
List<String> unit(Json rec, String key) {
  final slot = (rec['shots']! as Map)[key] as Map;
  final walk = (slot['shot'] as Map)['walk'] as String? ?? '';
  if (walk.isEmpty) return [key];
  final members = (rec['walks'] as Map?)?[walk] as List?;
  return members == null ? [key] : members.cast<String>().toList();
}

/// A stepless session capture of a login URL: the picture of that page,
/// whatever Claude flagged.
bool _loginPageShot(Shot shot) =>
    !shot.fresh && shot.steps.isEmpty && policy.isLoginUrl(shot.url);

/// Case and whitespace folded, as capture matches a text.
String _fold(String text) =>
    text.split(_space).where((word) => word.isNotEmpty).join(' ').toLowerCase();

/// Both aim at one element: the same text, or (icon-only) the same role inside
/// the same scope.
bool _same(Aim4 framed, Aim4 clicked) {
  if (framed.text.isNotEmpty || clicked.text.isNotEmpty) {
    return _fold(framed.text) == _fold(clicked.text);
  }
  return framed.role.isNotEmpty &&
      framed.within.isNotEmpty &&
      framed.role == clicked.role &&
      _fold(framed.within) == _fold(clicked.within);
}

/// The index of the click that runs on the page the previous shot showed: only
/// waits before it.
int? _firstClick(Shot shot) {
  for (final (i, step) in shot.steps.indexed) {
    if (step.kind != 'wait') return step.kind == 'click' ? i : null;
  }
  return null;
}

/// The walk with every shot's highlight and the click right after it on one
/// element agreeing.
///
/// Live, draft 462fb46c512a: two „Domeny”; one fix call moved the highlight to
/// nth 1, another the next click to nth 2, so the walk framed one and clicked
/// the other (each fix call sees only its own capture). The click takes the
/// highlight's aim (`within`, `nth`; its `lands` stays), except next to
/// [prefer], the capture a fix just changed: its side wins, so a deliberate
/// retarget of the click moves the frame with it and is never undone. A shot
/// taken logged out shows another page than the one the next click runs on:
/// never paired.
List<Shot> align(List<Shot> shots, {String prefer = ''}) {
  final out = [...shots];
  for (var k = 0; k + 1 < out.length; k++) {
    final shot = out[k];
    final next = out[k + 1];
    final i = _firstClick(next);
    if (shot.fresh || _loginPageShot(shot) || i == null) continue;
    final (:kind, aim: clicked, :lands) = next.steps[i];
    if (!_same(shot.highlight, clicked)) continue;
    if (next.key == prefer) {
      out[k] = shot.copyWith(highlight: clicked);
    } else {
      out[k + 1] = next.copyWith(
        steps: [...next.steps]
          ..[i] = (kind: kind, aim: shot.highlight, lands: lands),
      );
    }
  }
  return out;
}

/// The capture spec of one walk, and the index of each capture's shot step in
/// it; aligned first.
(Json, List<int>) walkSpec(List<Shot> shots) {
  final walk = align(shots);
  final others = {
    for (final s in walk)
      if (!s.fresh && !_loginPageShot(s)) s.url,
  };
  final starts = others.isNotEmpty
      ? others
      : {
          for (final s in walk)
            if (!s.fresh) s.url,
        };
  if (starts.length != 1 || walk.any((s) => s.fresh && s.steps.isNotEmpty)) {
    throw ShotError('bad-spec');
  }
  final steps = <Json>[];
  final at = <int>[];
  for (final shot in walk) {
    steps.addAll(shot.wireSteps());
    at.add(steps.length);
    final loggedOut = shot.fresh || (others.isNotEmpty && _loginPageShot(shot));
    steps.add({
      'shot': <String, Object?>{
        'name': shot.key,
        'highlight': wireAim(shot.highlight),
        if (loggedOut) ...{'fresh': true, 'url': shot.url},
      },
    });
  }
  final spec = <String, Object?>{
    'url': starts.single,
    'name': walk.first.key,
    'steps': steps,
    'highlight': null,
  };
  return (spec, at);
}

/// The capture spec of one unit: a standalone capture as before, or its walk.
Json specOf(List<Shot> shots) {
  final only = shots.first;
  if (shots.length == 1 && only.walk.isEmpty && !only.fresh) return only.spec();
  return walkSpec(shots).$1;
}

/// The key of the capture a 422 belongs to, and the error with `step` relative
/// to that capture.
///
/// A walk's step n belongs to the first shot at or after it; the shot step
/// itself is its highlight (step null, as a standalone capture's highlight
/// already is).
(String, Json) locate(List<Shot> shots, Json error) {
  if (shots.length == 1 && shots.first.walk.isEmpty) {
    return (shots.first.key, error);
  }
  final at = walkSpec(shots).$2;
  final n = error['step'] as int? ?? 0;
  var i = at.indexWhere((a) => a >= n);
  if (i < 0) i = at.length - 1;
  final first = at[i] - shots[i].steps.length;
  return (shots[i].key, {...error, 'step': n == at[i] ? null : n - first});
}

/// The captures to run, the walks (keys in order) and the drops, for one answer
/// with marker [keys].
///
/// A standalone capture runs only when the text has its marker; every capture
/// of
/// a usable walk runs (its clicks lead to the next shot), but only marked ones
/// are placed.
(Map<String, Shot>, Map<String, List<String>>, List<Json>) plan(
  List<Object?> raws,
  List<String> keys,
) {
  final (shots, bad) = parseShots(raws);
  final tainted = {
    for (final r in raws)
      if (r is Map && bad.contains('${r['key']}')) '${r['walk'] ?? ''}',
  };
  final walks = <String, List<String>>{};
  for (final MapEntry(:key, value: shot) in shots.entries) {
    if (shot.walk.isNotEmpty) (walks[shot.walk] ??= []).add(key);
  }
  for (final MapEntry(key: walk, value: members) in walks.entries.toList()) {
    try {
      if (tainted.contains(walk)) throw ShotError('bad-spec');
      final of = [for (final k in members) shots[k]!];
      walkSpec(of);
      for (final s in align(of)) {
        shots[s.key] = s;
      }
    } on ShotError {
      bad.addAll(walks.remove(walk)!);
    }
  }
  final run = {
    for (final MapEntry(:key, value: s) in shots.entries)
      if (!bad.contains(key) &&
          (walks.containsKey(s.walk) || (s.walk.isEmpty && keys.contains(key))))
        key: s,
  };
  final dropped = [
    for (final k in keys)
      if (!run.containsKey(k))
        <String, Object?>{
          'key': k,
          'reason': bad.contains(k) ? 'bad-spec' : 'no-request',
        },
  ];
  final order = [
    ...keys.where(run.containsKey),
    ...run.keys.where((k) => !keys.contains(k)),
  ];
  return ({for (final k in order) k: run[k]!}, walks, dropped);
}
