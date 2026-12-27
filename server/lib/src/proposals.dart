/// Claude's pending proposals of one draft, in `drafts/<id>/proposals.json`:
/// `seq` (next id), `list` (sorted, never overlapping) and `gone` (how the
/// last ones ended: stale, accepted, rejected). Positions are UTF-16 offsets.
/// `rev` moves when a proposal changes, so a click never applies what the
/// page did not show.
library;

import 'dart:math';

import 'package:draft_studio_server/src/atomic.dart';
import 'package:draft_studio_server/src/errors.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/sequence_matcher.dart';
import 'package:path/path.dart' as p;

/// A change in the old text, and how many units it adds.
typedef Change = ({int from, int to, int delta});

/// The file in the draft's folder.
const fileName = 'proposals.json';

/// How many endings and landed jobs are remembered.
const keep = 50;

/// Who on the phone may have written an answer: Claude there, or the phone's
/// own small model.
const phoneWriters = ['phoneClaude', 'phoneModel'];

/// Above this many character pairs the middle counts as one change.
const diffLimit = 2000000;

/// No pending proposal has that id.
class NoProposal extends KeyError {
  /// Nothing pending has the id [pid].
  new(int pid) : super('$pid');
}

/// The proposal changed since the caller saw it.
class StaleProposal extends ValueError {
  /// The proposal [pid] has another `rev`.
  new(int pid) : super('$pid');
}

/// What a draft without proposals has.
Json empty() => {'seq': 1, 'list': <Json>[], 'gone': <String, Object?>{}};

/// The proposals kept in the draft folder [path].
Json read(String path) => readJson(p.join(path, fileName)) as Json? ?? empty();

/// Keeps [data] in the draft folder [path], in one step.
void write(String path, Json data) =>
    writeText(p.join(path, fileName), encodePretty(data));

/// The part of the draft state the editor reads.
Json view(Json data) => {'proposals': data['list'], 'gone': data['gone']};

/// The pending proposals of [data].
List<Json> listOf(Json data) => (data['list']! as List).cast<Json>();

Json _gone(Json data) => data['gone']! as Json;

int _int(Json proposal, String key) => proposal[key]! as int;

/// The offset [units] in [text]; one inside a surrogate pair moves behind it.
int units(String text, int units) {
  if (units <= 0) return 0;
  if (units >= text.length) return text.length;
  final inPair =
      text.codeUnitAt(units) & 0xFC00 == 0xDC00 &&
      text.codeUnitAt(units - 1) & 0xFC00 == 0xD800;
  return inPair ? units + 1 : units;
}

/// [text] between two offsets.
String cut(String text, int start, int end) {
  final from = units(text, start);
  return text.substring(from, max(from, units(text, end)));
}

/// [text] with [insert] in place of what is between the offsets.
String replaceSpan(String text, int start, int end, String insert) =>
    text.substring(0, units(text, start)) +
    insert +
    text.substring(units(text, end));

int _width(Iterable<int> runes) =>
    runes.fold(0, (sum, rune) => sum + (rune > 0xFFFF ? 2 : 1));

/// The changed regions of [old], left to right.
List<Change> changes(String old, String now, {int limit = diffLimit}) {
  final (a, b) = (old.runes.toList(), now.runes.toList());
  final short = min(a.length, b.length);
  var head = 0;
  while (head < short && a[head] == b[head]) {
    head++;
  }
  var tail = 0;
  while (tail < short - head &&
      a[a.length - 1 - tail] == b[b.length - 1 - tail]) {
    tail++;
  }
  final (midA, midB) = (
    a.sublist(head, a.length - tail),
    b.sublist(head, b.length - tail),
  );
  if (midA.isEmpty && midB.isEmpty) return const [];
  final ops = midA.length * midB.length > limit
      ? [(oldStart: 0, oldEnd: midA.length, newStart: 0, newEnd: midB.length)]
      : edits(midA, midB);
  final before = _width(a.take(head));
  return [
    for (final op in ops)
      _change(
        before + _width(midA.take(op.oldStart)),
        _width(midA.getRange(op.oldStart, op.oldEnd)),
        _width(midB.getRange(op.newStart, op.newEnd)),
      ),
  ];
}

Change _change(int from, int was, int now) =>
    (from: from, to: from + was, delta: now - was);

/// The span carried through [regions]; null when one touches it, ends too.
(int, int)? shift(List<Change> regions, int start, int end) {
  if (regions.any((r) => r.from <= end && r.to >= start)) return null;
  final moved = regions
      .where((r) => r.to < start)
      .fold(0, (sum, r) => sum + r.delta);
  return (start + moved, end + moved);
}

/// [data] after the text went from [old] to [now]: touched ones are stale.
Json remap(Json data, String old, String now) {
  final regions = changes(old, now);
  if (regions.isEmpty) return data;
  final kept = <Json>[];
  final gone = {..._gone(data)};
  for (final q in listOf(data)) {
    if (shift(regions, _int(q, 'from'), _int(q, 'to')) case (
      final from,
      final to,
    )) {
      kept.add({...q, 'from': from, 'to': to});
    } else {
      gone['${q['id']}'] = 'stale';
    }
  }
  return {...data, 'list': kept, 'gone': _recent(gone)};
}

Json _recent(Json gone) =>
    Map.fromEntries(gone.entries.skip(max(0, gone.length - keep)));

/// [data] with [job] noted as landed, for the same write as its proposal.
Json mark(Json data, String job) {
  final all = [...?data['landed'] as List?, job];
  return {...data, 'landed': all.sublist(max(0, all.length - keep))};
}

List<Json> _byStart(Iterable<Json> all) =>
    [...all]..sort((a, b) => _int(a, 'from').compareTo(_int(b, 'from')));

/// Lands Claude's [replacement] for `[start, end)`, which now holds [span].
///
/// [revises] are the proposals it replaces, [missing] the screenshots it asked
/// for and did not get, [by] who on the phone wrote it ([phoneWriters]; null:
/// Claude on this PC). The outcome is `ok`, `gone` (one it revises is no
/// longer pending) or `overlap` (another one holds part of the span). An
/// answer equal to the text only retires what it revised, so it has no id.
({Json data, String outcome, int? id}) add(
  Json data,
  int start,
  int end,
  String replacement, {
  required List<int> revises,
  required String span,
  List<String> missing = const [],
  String? by,
}) {
  final (revised, others) = _split(data, revises);
  if (!revises.every((id) => revised.any((q) => q['id'] == id))) {
    return (data: data, outcome: 'gone', id: null);
  }
  if (others.any((q) => start < _int(q, 'to') && _int(q, 'from') < end)) {
    return (data: data, outcome: 'overlap', id: null);
  }
  final seq = _int(data, 'seq');
  final id = revises.firstOrNull ?? seq;
  final added = {
    'id': id,
    'from': start,
    'to': end,
    'replacement': replacement,
    'rev': revised.fold(0, (top, q) => max(top, _int(q, 'rev'))) + 1,
    if (missing.isNotEmpty) 'missing': missing,
    'by': ?by,
  };
  final changed = replacement != span;
  final next = {
    ...data,
    'seq': revises.isEmpty ? seq + 1 : seq,
    'list': _byStart([...others, if (changed) added]),
  };
  return (data: next, outcome: 'ok', id: changed ? id : null);
}

/// The proposals of [data] with one of [ids], and the rest.
(List<Json>, List<Json>) _split(Json data, List<int> ids) {
  final all = listOf(data);
  return (
    [...all.where((q) => ids.contains(q['id']))],
    [...all.where((q) => !ids.contains(q['id']))],
  );
}

/// The pending proposal [pid]. [rev] null takes it as it is; any other value
/// must be the one it has now.
Json find(Json data, int pid, Object? rev) {
  final found = listOf(data).where((q) => q['id'] == pid).firstOrNull;
  if (found == null) throw NoProposal(pid);
  if (rev != null && rev != found['rev']) throw StaleProposal(pid);
  return found;
}

/// The proposals once the span of [one] holds [newSpan]: later ones move
/// along, [one] stays while it still differs.
Json accepted(Json data, Json one, String newSpan) {
  final (start, end) = (_int(one, 'from'), _int(one, 'to'));
  final delta = newSpan.length - (end - start);
  final whole = newSpan == one['replacement'];
  Json moved(Json q) => _int(q, 'from') < end
      ? q
      : {...q, 'from': _int(q, 'from') + delta, 'to': _int(q, 'to') + delta};
  final list = <Json>[
    for (final q in listOf(data))
      if (q['id'] != one['id'])
        moved(q)
      else if (!whole)
        {...one, 'to': start + newSpan.length, 'rev': _int(one, 'rev') + 1},
  ];
  final gone = {..._gone(data), if (whole) '${one['id']}': 'accepted'};
  return {...data, 'list': list, 'gone': _recent(gone)};
}

/// The proposals once [one] is rejected: all of it, or down to [replacement]
/// (the changes kept) when that still differs from [span].
Json rejected(Json data, Json one, String? replacement, String span) {
  final (hit, others) = _split(data, [_int(one, 'id')]);
  if (replacement != null && replacement != span) {
    return {
      ...data,
      'list': _byStart([
        ...others,
        for (final q in hit)
          {...q, 'replacement': replacement, 'rev': _int(q, 'rev') + 1},
      ]),
    };
  }
  final gone = {..._gone(data), '${one['id']}': 'rejected'};
  return {...data, 'list': others, 'gone': _recent(gone)};
}

/// [data] with the proposals an undo brought back ([items], a save's
/// `revive`, placed on [text]).
///
/// Only one that an edit or a reject took away comes back, inside the text and
/// clear of every pending span; anything else is skipped (kuhy 2026-12-19).
Json revived(Json data, Object? items, String text) {
  if (items is! List) throw const ValueError('revive must be a list');
  final (list, gone) = ([...listOf(data)], {..._gone(data)});
  for (final item in items) {
    if (item case {
      'id': final int id,
      'from': final int start,
      'to': final int end,
      'replacement': final String replacement,
    }) {
      final took = const ['stale', 'rejected'].contains(gone['$id']);
      final inside = 0 <= start && start <= end && end <= text.length;
      final clear = list.every(
        (q) => end <= _int(q, 'from') || _int(q, 'to') <= start,
      );
      if (!took || !inside || !clear) continue;
      final missing = [...?item['missing'] as List?].whereType<String>();
      list.add({
        'id': id,
        'from': start,
        'to': end,
        'replacement': replacement,
        'rev': (item['rev'] as int? ?? 0) + 1,
        if (missing.isNotEmpty) 'missing': [...missing],
        if (phoneWriters.contains(item['by'])) 'by': item['by'],
      });
      gone.remove('$id');
    } else {
      throw const ValueError('bad revive');
    }
  }
  if (list.length == listOf(data).length) return data;
  return {...data, 'list': _byStart(list), 'gone': gone};
}

/// [data] without the proposals a redo dropped again ([ids], a save's `drop`).
Json dropped(Json data, Object? ids) {
  if (ids is! List || ids.any((id) => id is! int)) {
    throw const ValueError('drop must be a list of ids');
  }
  final (hit, others) = _split(data, ids.cast<int>());
  if (hit.isEmpty) return data;
  final gone = {..._gone(data), for (final q in hit) '${q['id']}': 'rejected'};
  return {...data, 'list': others, 'gone': _recent(gone)};
}

/// Claude's [ranges] once `[start, end)` became [size] units of its text.
List<List<int>> claudeAfter(
  List<List<int>> ranges,
  int start,
  int end,
  int size,
) {
  final delta = size - (end - start);
  final parts = <List<int>>[
    for (final [a, b] in ranges)
      if (b <= start)
        [a, b]
      else if (a >= end)
        [a + delta, b + delta]
      else ...[
        if (a < start) [a, start],
        if (b > end) [start + size, b + delta],
      ],
    if (size > 0) [start, start + size],
  ]..sort((x, y) => x[0] != y[0] ? x[0] - y[0] : x[1] - y[1]);
  final merged = <List<int>>[];
  for (final [a, b] in parts) {
    if (merged.lastOrNull case final last? when a <= last[1]) {
      last[1] = max(last[1], b);
    } else {
      merged.add([a, b]);
    }
  }
  return merged;
}
