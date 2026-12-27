/// What leaves the screenshot pipeline: the held view the client polls and the
/// released answer.
///
/// [release] swaps every resolved marker for its stored image, cuts the rest,
/// puts back the old images the answer lost (`keepimg.dart`), runs
/// `stripInvented` as the last gate, and logs the answer in the draft's
/// history.
///
/// kuhy (2026-11-27: "it suggested edits but the images stayed the same"): a
/// proposal whose every planned shot was dropped is never released as a
/// text-only replacement. [failed] holds it; [lost] names the shots and why.
library;

import 'package:draft_studio_server/src/capture/pending.dart';
import 'package:draft_studio_server/src/claude.dart';
import 'package:draft_studio_server/src/held.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/keepimg.dart' as keepimg;
import 'package:draft_studio_server/src/links.dart';
import 'package:draft_studio_server/src/log.dart';
import 'package:draft_studio_server/src/proposalapi.dart' as proposalapi;
import 'package:draft_studio_server/src/proposals.dart' as proposals;
import 'package:draft_studio_server/src/shotreq.dart';
import 'package:draft_studio_server/src/store.dart';

/// The shots dropped from a record so far: `{"key", "reason"}` each.
List<Json> droppedOf(Json rec) => (rec['dropped']! as List).cast<Json>();

String _text(Json rec) => (rec['answer']! as Map)['text']! as String;

/// Names of the draft's stored images: the only ones Claude may link.
List<String> stored(Store store, String draftId) => [
  for (final item in store.listAssets(draftId)) item['name']! as String,
];

/// Claude's text without the image links it invented; [ClaudeError] when one
/// cannot be cut.
(String, List<String>) strip(Store store, Json rec, String text) {
  final (String, List<String>) result;
  try {
    result = stripInvented(
      text,
      stored(store, rec['draftId']! as String),
      kuhy: rec['kuhy']! as String,
    );
  } on LinkError catch (e) {
    throw ClaudeError('dropped: $e');
  }
  if (result.$2.isNotEmpty) {
    log.warning('stripped invented image links: ${result.$2}');
  }
  return result;
}

/// The shots the text asks for (marker lines) that did not resolve.
List<Json> lost(Json rec) {
  final slots = slotsOf(rec);
  final reasons = <Object?, Object?>{
    for (final d in droppedOf(rec)) d['key']: d['reason'],
    for (final MapEntry(:key, value: slot) in slots.entries)
      if (slot['state'] == 'dropped') key: slot['reason'],
  };
  return [
    for (final key in markers(_text(rec)))
      if (slots[key]?['state'] != 'done')
        {'key': key, 'reason': reasons[key] ?? 'capture'},
  ];
}

/// A proposal that asks for screenshots and none of them was taken, with
/// nothing left to wait for.
bool failed(Json rec) {
  if (rec['kind'] != 'proposal' ||
      slotsOf(rec).values.any((s) => waiting.contains(s['state']))) {
    return false;
  }
  final wanted = markers(_text(rec));
  return wanted.isNotEmpty && lost(rec).length == wanted.length;
}

/// The held answer's span in the draft text now, mapped through every edit
/// since the ask.
///
/// Same mapping as `proposalapi.land`, so a tab draws the range the answer will
/// land on. (null, null): a first draft, or an edit touched the span (the
/// answer will land stale).
(int?, int?) movedSpan(Json rec, String text) {
  final ask = rec['ask']! as Map;
  if ((ask['from'], ask['to']) case (final int from, final int to)) {
    final moved = proposals.shift(
      proposals.changes(ask['text']! as String, text),
      from,
      to,
    );
    if (moved != null) return moved;
  }
  return (null, null);
}

/// What the client sees of a held answer (documented in `docs/claude-shots.md`);
/// [text] is the draft now.
Json heldView(PendingStore pending, Json rec, String text) {
  final slots = slotsOf(rec).values;
  final rids = {
    for (final s in slots)
      if (s['state'] == 'pending') s['rid'],
  };
  final (start, end) = movedSpan(rec, text);
  return {
    'id': rec['id'],
    'kind': rec['kind'],
    'from': start,
    'to': end,
    'requests': [
      for (final r in pending.listPending())
        if (rids.contains(r['id'])) r,
    ],
    'login': {
      for (final s in slots)
        if (s['state'] == 'login') s['origin']! as String,
    }.toList()..sort(),
    'busy': slots.any((s) => s['state'] == 'busy'),
    'tries': rec['tries'] ?? 0,
    'failed': failed(rec) ? lost(rec) : <Json>[],
  };
}

/// The answer's text with the old images a proposal must keep, and the markers
/// to swap for them (`keepimg.dart`).
(String, Map<String, String>) _keptImages(Json rec, Map<String, String> done) {
  final text = _text(rec);
  if (rec['kind'] != 'proposal') return (text, const {});
  final ask = rec['ask']! as Map;
  final before = ask['text']! as String;
  return keepimg.restore(
    text,
    [
      proposals.cut(before, ask['from']! as int, ask['to']! as int),
      ask['previous']! as String,
    ],
    ask['instruction']! as String,
    done,
  );
}

/// The final text: images in, failed lines out, last gate run; logged in the
/// draft's history.
Json release(Store store, HeldStore holds, Json rec) {
  final slots = slotsOf(rec);
  final done = {
    for (final MapEntry(:key, value: slot) in slots.entries)
      if (slot['state'] == 'done') key: slot['md']! as String,
  };
  var (text, cut) = substitute(_text(rec), done);
  final listed = {for (final d in droppedOf(rec)) d['key']};
  rec['dropped'] = [
    ...droppedOf(rec),
    for (final k in cut)
      if (!listed.contains(k))
        <String, Object?>{'key': k, 'reason': slots[k]?['reason'] ?? 'capture'},
  ];
  final (kept, back) = _keptImages(rec, done);
  // The old image stays where its new shot is missing (kuhy: never a silent
  // loss).
  if (back.isNotEmpty) (text, _) = substitute(kept, {...done, ...back});
  try {
    (text, _) = stripInvented(
      text,
      stored(store, rec['draftId']! as String),
      kuhy: rec['kuhy']! as String,
    );
  } on LinkError {
    // Never expected: the swapped-in links are clean; fall back to no images.
    (text, _) = substitute(_text(rec), {});
  }
  if (droppedOf(rec).isNotEmpty) {
    log.warning('dropped screenshots: ${rec['dropped']}');
  }
  final result = _deliver(store, rec, text);
  if (rec.containsKey('id')) {
    rec
      ..['status'] = released
      ..['result'] = result;
    holds.put(rec);
  }
  return result;
}

Json _deliver(Store store, Json rec, String text) {
  final did = rec['draftId']! as String;
  final ask = (rec['ask']! as Map).cast<String, Object?>();
  final dropped = droppedOf(rec);
  // partial: a screenshot the answer asked for is missing; the proposal keeps
  // which (`missing`).
  final extra = <String, Object?>{
    'stripped': rec['stripped'],
    'dropped': dropped,
    'partial': dropped.isNotEmpty,
  };
  if (rec['kind'] == 'proposal') {
    final out = <String, Object?>{
      'replacement': text,
      'from': ask['from'],
      'to': ask['to'],
      ...extra,
      // The proposal now lives on the server.
      ...proposalapi.land(
        store,
        did,
        ask,
        text,
        job: rec['job'] as String? ?? '',
        missing: [for (final d in dropped) d['key']! as String],
        by: rec['by'] as String?,
      ),
    };
    store.log(did, {
      'type': 'proposal',
      'instruction': ask['instruction'],
      'previous': ask['previous'],
      'by': ?rec['by'],
      ...out,
    });
    return out;
  }
  final meta = store.get(did)['meta']! as Map;
  final patch = <String, Object?>{
    'text': text,
    'phase': 'editing',
    'claude': [
      if (text.isNotEmpty) [0, text.length],
    ],
    // Which phone model wrote it; null, the PC, takes an older name away.
    'by': rec['by'],
  };
  final subject = (rec['answer']! as Map)['subject'] as String?;
  if (meta['kind'] == 'mail' &&
      meta['subjectAuthor'] != 'you' &&
      subject != null &&
      subject.isNotEmpty) {
    patch['subject'] = subject;
    patch['subjectAuthor'] = 'claude';
  }
  // The landing: one atomic write.
  final state = store.save(
    did,
    patch,
    kind: 'draft',
    job: rec['job'] as String?,
  );
  if ((rec['stripped']! as List).isNotEmpty) {
    store.log(did, {'type': 'stripped', 'stripped': rec['stripped']});
  }
  if (dropped.isNotEmpty) {
    store.log(did, {'type': 'dropped', 'dropped': dropped});
  }
  return {'questions': <Object?>[], 'state': state, ...extra};
}
