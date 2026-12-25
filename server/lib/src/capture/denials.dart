/// Denials kept per draft until kuhy clears them (kuhy, 2026-11-27).
///
/// Every walk showed a card for the same chat widget preflight, denied by hand
/// each time. So a (method, URL) pair kuhy denies (a deny, or the rest of a
/// partial grant) is stored in `<data dir>/drafts/<id>/denials.json` and failed
/// again in every later run of that draft, its OPTIONS twin with it:
///
///     {"denials": [{"request": ["POST", "https://..."], "denied": <epoch s>}]}
///
/// oldest first.
///
/// - it only ever blocks more; a denied click is not kept (a fix run may move
///   its step index), and the one-run `sent` denials of a replay are not
/// either;
/// - a kept pair is never written into a new permission record, so a clear
///   takes
///   effect at the next run;
/// - the twin is its own row, unless the same decision granted it;
/// - a grant of a pair lifts it and its twin;
/// - clearing a write clears its preflight with it.
///
/// Every change bumps the change feed. All of it is synchronous, so the listing
/// answers while a capture runs.
library;

import 'package:draft_studio_server/src/capture/partial.dart';
import 'package:draft_studio_server/src/capture/spec.dart';
import 'package:draft_studio_server/src/capture/volatile.dart';
import 'package:draft_studio_server/src/clock.dart';
import 'package:draft_studio_server/src/errors.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/store.dart';
import 'package:path/path.dart' as p;

/// The file of a draft's kept denials.
const denialsFile = 'denials.json';

/// `clear` is neither "all" nor a non-empty list of [method, url] string pairs.
class BadClear extends ValueError {
  /// What was wrong.
  const new([super.message]);
}

/// The pairs to clear (methods upper-cased), or null for "all"; [BadClear]
/// otherwise.
List<Request>? parseClear(Object? body) {
  final raw = body is Map ? body['clear'] : null;
  if (raw == 'all') return null;
  if (raw is! List || raw.isEmpty) throw const BadClear('clear');
  return [for (final pair in raw) _picked(pair)];
}

Request _picked(Object? pair) => switch (pair) {
  [final String method, final String url] => (method.toUpperCase(), url),
  _ => throw const BadClear('clear'),
};

/// The kept denials of each draft of one data dir.
class Denials {
  /// The denials of [store]'s drafts.
  new(this.store);

  /// Where the drafts are.
  final Store store;

  // DraftNotFound for a bad or missing id.
  String _path(String draftId) => p.join(store.dir(draftId), denialsFile);

  Map<Request, double> _read(String draftId) {
    final data = readJson(_path(draftId)) as Json? ?? const {};
    // A row skipped in silence would be lost on the next write.
    final kept = <Request, double>{};
    for (final row in data['denials'] as List<Object?>? ?? const []) {
      if (row case {'request': final request, 'denied': final num denied}) {
        kept[pairOf(request)] = denied.toDouble();
      } else {
        throw ValueError('not a kept denial: $row');
      }
    }
    return kept;
  }

  void _change(
    String draftId,
    Map<Request, double> old,
    Map<Request, double> kept,
  ) {
    // Entries are only added or removed, never rewritten.
    if (old.length == kept.length && old.keys.every(kept.containsKey)) return;
    writeJson(_path(draftId), _listing(kept));
    store.feed.bump(draftId);
  }

  /// kuhy denied these: keep them and their twins failed, except what the same
  /// decision [granted]. A pair already kept keeps its first time.
  void add(
    String draftId,
    List<Request> requests, [
    List<Request> granted = const [],
  ]) {
    final old = _read(draftId);
    final time = (now() * 1000).round() / 1000;
    final kept = {...old};
    for (final request in withTwins(requests)) {
      if (!granted.contains(request)) kept.putIfAbsent(request, () => time);
    }
    _change(draftId, old, kept);
  }

  /// kuhy granted these: forget their denials and their twins'.
  void lift(String draftId, List<Request> requests) =>
      _drop(draftId, withTwins(requests).toSet());

  /// `POST /api/drafts/<id>/denials {"clear": ...}`: the listing after it.
  Json clear(String draftId, Object? body) {
    final picked = parseClear(body);
    _drop(draftId, picked == null ? null : withTwins(picked).toSet());
    return listing(draftId);
  }

  void _drop(String draftId, Set<Request>? gone) {
    final old = _read(draftId);
    _change(draftId, old, {
      if (gone != null)
        for (final MapEntry(:key, :value) in old.entries)
          if (!gone.contains(key)) key: value,
    });
  }

  /// `GET /api/drafts/<id>/denials`.
  Json listing(String draftId) => _listing(_read(draftId));

  /// The draft's kept denials as one [Denial] for every step (none: empty).
  List<Denial> denial(String draftId) {
    final kept = _read(draftId).keys.toList();
    return [if (kept.isNotEmpty) Denial(0, click: false, requests: kept)];
  }
}

Json _listing(Map<Request, double> kept) {
  // Dart's sort is not stable: the insertion index breaks ties.
  final rows = kept.entries.indexed.toList()
    ..sort((a, b) {
      final byTime = a.$2.value.compareTo(b.$2.value);
      return byTime != 0 ? byTime : a.$1.compareTo(b.$1);
    });
  return {
    'denials': [
      for (final (_, MapEntry(:key, :value)) in rows)
        {
          'request': [key.$1, key.$2],
          'denied': value,
        },
    ],
  };
}
