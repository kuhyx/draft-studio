/// Landing, accepting and rejecting proposals on the server (shapes in
/// proposals.dart).
///
/// `POST /api/drafts/<id>/proposals/<pid>/accept` with
/// `{"rev"?: n, "text"?: <what the span becomes>}` applies the change to the
/// draft text (a new version, Claude's tint on it) and answers the draft
/// state; `text` accepts only some hunks (the proposal stays for the rest).
/// `.../reject` with `{"rev"?: n, "replacement"?: <what stays proposed>}`
/// drops the proposal, or only the hunks left out of `replacement`.
/// 404 no-proposal; 409 stale (rev moved: the body carries the current
/// `state`); 400 bad-resolve. Every change bumps the change feed, so the other
/// tabs follow within a second.
library;

import 'package:draft_studio_server/src/apiutil.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/proposals.dart' as proposals;
import 'package:draft_studio_server/src/store.dart';

/// The route: draft id, proposal id, accept or reject. The number may be too
/// long for an int; no proposal has such an id.
final RegExp route = RegExp(
  r'^/api/drafts/([^/]+)/proposals/([0-9]+)/(accept|reject)$',
);

/// Claude's answer for the span of [ask] (asked on `ask["text"]`) as a pending
/// proposal.
///
/// `outcome`: ok | stale (an edit touched the span since it was asked) | gone |
/// overlap | known (the answer of [job] landed before). [job] is the job that
/// asked (jobs.dart, or the phone's own id); it is noted in the same write as
/// the proposal (`Store.landed`). [by] names the phone's writer
/// (phoneapi.dart). [missing] are the keys of the screenshots the answer asked
/// for and did not get (kept on the proposal).
Json land(
  Store store,
  String draftId,
  Json ask,
  String replacement, {
  String job = '',
  List<String> missing = const [],
  String? by,
}) {
  if (job.isNotEmpty && store.landed(draftId, job)) {
    return {'outcome': 'known', 'proposal': null};
  }
  final path = store.dir(draftId);
  final text = store.get(draftId)['text']! as String;
  var data = proposals.read(path);
  final moved = proposals.shift(
    proposals.changes(ask['text']! as String, text),
    ask['from']! as int,
    ask['to']! as int,
  );
  var outcome = 'stale';
  int? pid;
  if (moved case (final start, final end)) {
    final added = proposals.add(
      data,
      start,
      end,
      replacement,
      revises: (ask['revises'] as List? ?? const []).cast<int>(),
      span: proposals.cut(text, start, end),
      missing: missing,
      by: by,
    );
    data = added.data;
    outcome = added.outcome;
    pid = added.id;
  }
  if (outcome == 'ok' || job.isNotEmpty) {
    proposals.write(path, job.isEmpty ? data : proposals.mark(data, job));
    store.feed.bump(draftId);
  }
  return {'outcome': outcome, 'proposal': pid};
}

/// The draft state, the proposal and the body's optional text [field] of a
/// resolve call, checked.
(Json, Json, String?) _checked(
  Store store,
  String draftId,
  int pid,
  Json body,
  String field,
) {
  final state = store.get(draftId);
  final value = body[field];
  if (value is! String?) throw ApiError(400, 'bad-resolve');
  try {
    final found = proposals.find(
      proposals.read(store.dir(draftId)),
      pid,
      body['rev'],
    );
    return (state, found, value);
  } on proposals.NoProposal {
    throw ApiError(404, 'no-proposal');
  } on proposals.StaleProposal {
    throw ApiError(409, 'stale', extra: {'state': state});
  }
}

/// The route body: accepts or rejects one pending proposal; the draft state.
Json resolve(
  Store store,
  String draftId,
  int pid,
  String action,
  Object? body,
) {
  if (body is! Json) throw ApiError(400, 'bad-json');
  return (action == 'accept' ? accept : reject)(store, draftId, pid, body);
}

/// Applies the proposal (or some of its hunks) to the draft text; the new
/// state.
Json accept(Store store, String draftId, int pid, Json body) {
  final (state, found, chosen) = _checked(store, draftId, pid, body, 'text');
  final newSpan = chosen ?? found['replacement']! as String;
  final start = found['from']! as int;
  final end = found['to']! as int;
  final text = state['text']! as String;
  if (newSpan == proposals.cut(text, start, end)) return state;
  final path = store.dir(draftId);
  final data = proposals.accepted(proposals.read(path), found, newSpan);
  final claude = proposals.claudeAfter(
    [for (final range in state['claude']! as List) (range as List).cast()],
    start,
    end,
    newSpan.length,
  );
  proposals.write(path, data);
  final patch = {
    'text': proposals.replaceSpan(text, start, end, newSpan),
    'claude': claude,
  };
  return store.save(draftId, patch, kind: 'accept', remap: false);
}

/// Drops the proposal, or the hunks left out of `replacement`; the new state.
Json reject(Store store, String draftId, int pid, Json body) {
  final (state, found, replacement) = _checked(
    store,
    draftId,
    pid,
    body,
    'replacement',
  );
  final span = proposals.cut(
    state['text']! as String,
    found['from']! as int,
    found['to']! as int,
  );
  final path = store.dir(draftId);
  proposals.write(
    path,
    proposals.rejected(proposals.read(path), found, replacement, span),
  );
  store.feed.bump(draftId);
  return store.get(draftId);
}
