/// A partial grant (kuhy, 2026-11-27): some of a card's blocked requests are
/// allowed, the rest are kept as a denial (failed again, never sent, no new
/// card).
///
/// A write on another origin is preceded by a CORS preflight, an OPTIONS to the
/// same URL. So an allowed pair takes its OPTIONS twin along, and a pair left
/// blocked does too: the preflight is never a separate decision. A [submit]
/// pair (a form action) has no preflight.
library;

import 'package:draft_studio_server/src/capture/page.dart';
import 'package:draft_studio_server/src/capture/spec.dart';
import 'package:draft_studio_server/src/capture/volatile.dart';
import 'package:draft_studio_server/src/errors.dart';
import 'package:draft_studio_server/src/json.dart';

/// The method of a CORS preflight.
const options = 'OPTIONS';

/// The `allow` body is not a non-empty list of [method, url] string pairs.
class BadAllow extends ValueError {
  /// What was wrong.
  const new([super.message]);
}

/// An allowed pair is not one the card blocked.
class NotBlocked extends ValueError {
  /// Which pairs were picked.
  const new([super.message]);
}

/// The pairs kuhy picked (methods upper-cased), or null for a body without
/// `allow` (grant all).
List<Request>? parse(Object? body) {
  if (body == null) return null;
  if (body is! Map) throw const BadAllow('body');
  final raw = body['allow'];
  if (raw == null) return null;
  if (raw is! List || raw.isEmpty) throw const BadAllow('allow');
  return [for (final pair in raw) _picked(pair)];
}

Request _picked(Object? pair) => switch (pair) {
  [final String method, final String url] => (method.toUpperCase(), url),
  _ => throw const BadAllow('allow'),
};

/// The pairs plus the OPTIONS preflight of each write, in order, once each.
List<Request> withTwins(List<Request> pairs) => {
  ...pairs,
  for (final (method, url) in pairs)
    if (method != options && method != submit) (options, url),
}.toList();

/// A card's rows: each pair once, first-seen order, with the first write any of
/// its repeats announced.
///
/// A page may send the same request twice in one click: the card asks once, and
/// its `allow` keeps every copy, so the grant lets each repeat through.
(List<Request>, List<String?>) distinct(
  List<Object?> blocked,
  List<Object?> announces,
) {
  if (blocked.length != announces.length) {
    throw const ValueError('blocked and announces differ in length');
  }
  final rows = <Request, String?>{};
  for (final (i, row) in blocked.indexed) {
    final pair = pairOf(row);
    // A repeat keeps the pair's first-seen place.
    rows[pair] ??= announces[i] as String?;
  }
  return (rows.keys.toList(), rows.values.toList());
}

/// A pair as a record file holds it (a two-item list) or as one is already.
Request pairOf(Object? row) => switch (row) {
  (final String method, final String url) => (method, url),
  [final Object? method, final Object? url] => ('$method', '$url'),
  _ => throw ValueError('not a request pair: $row'),
};

/// The pairs of a JSON list of pairs.
List<Request> pairsOf(Object? rows) => [
  for (final row in rows! as List<Object?>) pairOf(row),
];

/// What the re-run of card [rec] allows and what stays denied; [NotBlocked]
/// before anything changes.
(Grant, Denial?) split(Json rec, List<Request> picked) {
  final allow = rec['allow']! as Json;
  final requests = pairsOf(allow['requests']);
  final blocked = pairsOf(rec['blocked'] ?? allow['requests']);
  if (picked.any((pair) => !blocked.contains(pair))) {
    throw NotBlocked('$picked');
  }
  // Every repeat the click sent.
  final allowed = [
    for (final r in withTwins(picked))
      for (
        var i = blocked.contains(r)
            ? requests.where((sent) => sent == r).length
            : 1;
        i > 0;
        i--
      )
        r,
  ];
  final denied = [
    for (final r in withTwins([
      for (final b in blocked)
        if (!allowed.contains(b)) b,
    ]))
      if (!allowed.contains(r)) r,
  ];
  // Earlier grants of the same step.
  final prior = [
    for (final r in requests)
      if (!blocked.contains(r)) r,
  ];
  final step = rec['step']! as int;
  return (
    Grant(
      step,
      click: allow['click'] == true,
      requests: [...prior, ...allowed],
    ),
    denied.isEmpty ? null : Denial(step, click: false, requests: denied),
  );
}
