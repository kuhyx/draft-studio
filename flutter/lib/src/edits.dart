/// Changes between two texts, and what they do to marks on the text.
///
/// Every position counts UTF-16 units, like Dart strings and the server.
library;

import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

/// A stretch `[from, to)` of a text.
typedef Range = (int, int);

/// Replaces `[from, to)` of a text by [insert].
@immutable
class Splice {
  /// Creates the change.
  const new(this.from, this.to, this.insert);

  /// Start in the old text.
  final int from;

  /// End in the old text.
  final int to;

  /// What stands there in the new text.
  final String insert;

  /// How many units longer the text gets.
  int get delta => insert.length - (to - from);

  @override
  bool operator ==(Object other) =>
      other is Splice &&
      other.from == from &&
      other.to == to &&
      other.insert == insert;

  @override
  int get hashCode => Object.hash(from, to, insert);

  @override
  String toString() => 'Splice($from, $to, "$insert")';
}

/// Above this many pairs a diff is not worth its time: one change covers it.
const _limit = 2000000;

bool _isHigh(int unit) => unit & 0xFC00 == 0xD800;
bool _isLow(int unit) => unit & 0xFC00 == 0xDC00;

/// The one stretch in which [old] and [now] differ; null when they are equal.
/// It never cuts an emoji in half.
Splice? oneSplice(String old, String now) {
  if (old == now) return null;
  final most = min(old.length, now.length);
  var head = 0;
  while (head < most && old.codeUnitAt(head) == now.codeUnitAt(head)) {
    head++;
  }
  if (head > 0 && _isHigh(old.codeUnitAt(head - 1))) head--;
  var tail = 0;
  while (tail < most - head &&
      old.codeUnitAt(old.length - 1 - tail) ==
          now.codeUnitAt(now.length - 1 - tail)) {
    tail++;
  }
  if (tail > 0 && _isLow(old.codeUnitAt(old.length - tail))) tail--;
  return Splice(
    head,
    old.length - tail,
    now.substring(head, now.length - tail),
  );
}

/// The changed stretches from [old] to [now], letter by letter.
List<Splice> diffChars(String old, String now) {
  final all = oneSplice(old, now);
  if (all == null) return const [];
  List<String> letters(String text) => [
    for (final rune in text.runes) String.fromCharCode(rune),
  ];
  return _diff(
    letters(old.substring(all.from, all.to)),
    letters(all.insert),
    all,
  );
}

final _word = RegExp(
  r'\s+|[\p{L}\p{N}_]+|[^\s\p{L}\p{N}_]',
  unicode: true,
);

/// The changed stretches from [old] to [now] in whole words: what the owner
/// takes or leaves one by one.
List<Splice> diffWords(String old, String now) {
  List<String> words(String text) => [
    for (final match in _word.allMatches(text)) match[0]!,
  ];
  if (old == now) return const [];
  return _diff(words(old), words(now), Splice(0, old.length, now));
}

/// The longest common row of [a] and [b] stays; [whole] is the change that
/// covers them all, for texts too long to compare.
List<Splice> _diff(List<String> a, List<String> b, Splice whole) {
  final n = a.length;
  final m = b.length;
  if (n == 0 || m == 0 || n * m > _limit) return [whole];
  final row = m + 1;
  final common = Uint32List((n + 1) * row);
  for (var i = n - 1; i >= 0; i--) {
    for (var j = m - 1; j >= 0; j--) {
      common[i * row + j] = a[i] == b[j]
          ? common[(i + 1) * row + j + 1] + 1
          : max(common[(i + 1) * row + j], common[i * row + j + 1]);
    }
  }
  final out = <Splice>[];
  var from = whole.from;
  var to = whole.from;
  final insert = StringBuffer();
  void close() {
    if (to > from || insert.isNotEmpty) {
      out.add(Splice(from, to, insert.toString()));
    }
    insert.clear();
    from = to;
  }

  var i = 0;
  var j = 0;
  while (i < n || j < m) {
    if (i < n && j < m && a[i] == b[j]) {
      close();
      from = to += a[i].length;
      i++;
      j++;
    } else if (j == m ||
        (i < n && common[(i + 1) * row + j] >= common[i * row + j + 1])) {
      to += a[i++].length;
    } else {
      insert.write(b[j++]);
    }
  }
  close();
  return out;
}

/// [text] with every change of [splices] made.
String applySplices(String text, List<Splice> splices) {
  final out = StringBuffer();
  var at = 0;
  for (final splice in splices) {
    out
      ..write(text.substring(at, splice.from))
      ..write(splice.insert);
    at = splice.to;
  }
  out.write(text.substring(at));
  return out.toString();
}

/// Where [pos] of the old text lies in the new one. In the middle of a change
/// or at a mere insert it goes behind the new text if [after].
int mapPos(List<Splice> splices, int pos, {required bool after}) {
  var shift = 0;
  for (final splice in splices) {
    final Splice(:from, :to, :insert) = splice;
    if (pos < from) break;
    if (pos <= to) {
      final behind = from == to ? after : pos == to || (pos > from && after);
      return from + shift + (behind ? insert.length : 0);
    }
    shift += splice.delta;
  }
  return pos + shift;
}

/// Sorted, without empty ones, and with touching ones joined.
List<Range> normalize(Iterable<Range> ranges) {
  final sorted = [
    for (final range in ranges)
      if (range.$2 > range.$1) range,
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  final out = <Range>[];
  for (final (from, to) in sorted) {
    if (out.isNotEmpty && from <= out.last.$2) {
      out.last = (out.last.$1, max(out.last.$2, to));
    } else {
      out.add((from, to));
    }
  }
  return out;
}

/// Claude's [ranges] after the owner made the changes [splices]: what he
/// typed is his, also inside Claude's words.
List<Range> carryRanges(List<Range> ranges, List<Splice> splices) {
  var out = normalize([
    for (final (from, to) in ranges)
      (
        mapPos(splices, from, after: true),
        mapPos(splices, to, after: false),
      ),
  ]);
  var shift = 0;
  for (final splice in splices) {
    final from = splice.from + shift;
    final to = from + splice.insert.length;
    shift += splice.delta;
    out = normalize([
      for (final (a, b) in out) ...[(a, min(b, from)), (max(a, to), b)],
    ]);
  }
  return out;
}

/// `[from, to]` after [splices], or null if one of them touches it, the ends
/// included. The server drops a proposal by the same rule.
Range? carrySpan(Range span, List<Splice> splices) {
  var shift = 0;
  for (final splice in splices) {
    if (splice.from <= span.$2 && splice.to >= span.$1) return null;
    if (splice.to < span.$1) shift += splice.delta;
  }
  return (span.$1 + shift, span.$2 + shift);
}

/// A text and the stretches of it that Claude wrote.
@immutable
class Tinted {
  /// Creates the pair.
  const new(this.text, this.claude);

  /// The words.
  final String text;

  /// Claude's stretches: sorted, apart from each other.
  final List<Range> claude;
}

/// Joins two texts that both grew from [base]: neither side loses what it
/// wrote, and what one side removed is gone.
Tinted merge(String base, Tinted mine, Tinted theirs) {
  if (mine.text == base || mine.text == theirs.text) return theirs;
  if (theirs.text == base) return mine;
  final ours = diffChars(base, mine.text);
  final others = diffChars(base, theirs.text);
  final cuts = {
    0,
    base.length,
    for (final splice in ours.followedBy(others)) ...[splice.from, splice.to],
  }.toList()..sort();
  final text = StringBuffer();
  final claude = <Range>[];
  void copy(Tinted side, int from, int to) {
    final shift = text.length - from;
    text.write(side.text.substring(from, to));
    for (final (a, b) in side.claude) {
      claude.add((max(a, from) + shift, min(b, to) + shift));
    }
  }

  String insertedAt(List<Splice> splices, int pos) => [
    for (final splice in splices)
      if (splice.from == pos) splice.insert,
  ].join();
  bool removes(List<Splice> splices, int from, int to) =>
      splices.any((splice) => splice.from <= from && splice.to >= to);
  void copyInsert(Tinted side, List<Splice> splices, int pos) {
    final from = mapPos(splices, pos, after: false);
    copy(side, from, from + insertedAt(splices, pos).length);
  }

  for (final (index, pos) in cuts.indexed) {
    copyInsert(mine, ours, pos);
    // Both sides wrote the same there: once is enough.
    if (insertedAt(ours, pos) != insertedAt(others, pos)) {
      copyInsert(theirs, others, pos);
    }
    if (index + 1 == cuts.length) break;
    final next = cuts[index + 1];
    if (removes(ours, pos, next) || removes(others, pos, next)) continue;
    final from = mapPos(ours, pos, after: true);
    copy(mine, from, from + next - pos);
  }
  return Tinted(text.toString(), normalize(claude));
}
