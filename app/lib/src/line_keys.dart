import 'dart:math' as math;

import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/markdown_blocks.dart';

/// What a key does to a text: the changes, counted in the text before them,
/// and the selection after them, from its fixed to its moving end.
typedef KeyEdit = ({List<Splice> splices, Range selection});

/// Where the line with [at] starts.
int lineStart(String text, int at) =>
    at == 0 ? 0 : text.lastIndexOf('\n', at - 1) + 1;

/// Where the line with [at] ends.
int lineEnd(String text, int at) => switch (text.indexOf('\n', at)) {
  -1 => text.length,
  final end => end,
};

const _indent = '  ';
const _open = '<!--';
const _close = '-->';
const _brackets = '()[]{}';
final _spaces = RegExp(r'\s*');
final _spacesBehind = RegExp(r'\s*$');
final _word = RegExp(r'\S');

Range _inOrder(Range selection) => (
  math.min(selection.$1, selection.$2),
  math.max(selection.$1, selection.$2),
);

/// The lines of [selection]. A line it only touches the start of is none.
Range _linesOf(String text, Range selection) {
  final (from, to) = _inOrder(selection);
  final last = from < to && to == lineStart(text, to) ? to - 1 : to;
  return (lineStart(text, from), lineEnd(text, last));
}

/// The same words are selected after [splices].
KeyEdit _keeping(Range selection, List<Splice> splices) {
  final (base, extent) = selection;
  return (
    splices: splices,
    selection: (
      mapPos(splices, base, after: base < extent),
      mapPos(splices, extent, after: extent < base),
    ),
  );
}

/// The selection goes behind what comes in at its ends.
KeyEdit _behind(Range selection, List<Splice> splices) => (
  splices: splices,
  selection: (
    mapPos(splices, selection.$1, after: true),
    mapPos(splices, selection.$2, after: true),
  ),
);

/// How wide the spaces are that the line from [start] begins with.
int _indentOf(String text, int start) => columnsOf(
  _spaces.matchAsPrefix(text.substring(start, lineEnd(text, start)))!.group(0)!,
);

/// Puts the selected lines above the one before them, or below the next one.
KeyEdit? moveLines(String text, Range selection, {required bool isDown}) {
  final (from, to) = _linesOf(text, selection);
  if (isDown ? to == text.length : from == 0) return null;
  final next = isDown ? to + 1 : lineStart(text, from - 1);
  final end = lineEnd(text, next);
  final line = text.substring(next, end);
  final size = isDown ? line.length + 1 : -line.length - 1;
  return (
    splices: isDown
        ? [Splice(from, from, '$line\n'), Splice(to, end, '')]
        : [Splice(next, from, ''), Splice(to, to, '\n$line')],
    selection: (
      math.min(text.length, selection.$1 + size),
      math.min(text.length, selection.$2 + size),
    ),
  );
}

/// Writes the selected lines a second time; the copy [isDown] is selected.
KeyEdit copyLines(String text, Range selection, {required bool isDown}) {
  final (from, to) = _linesOf(text, selection);
  final lines = text.substring(from, to);
  final splices = [
    if (isDown) Splice(from, from, '$lines\n') else Splice(to, to, '\n$lines'),
  ];
  return selection.$1 == selection.$2
      ? (
          splices: splices,
          selection: switch (mapPos(splices, selection.$1, after: isDown)) {
            final at => (at, at),
          },
        )
      : _keeping(selection, splices);
}

/// Drops the selected lines. The cursor goes to the line below them.
KeyEdit deleteLines(String text, Range selection) {
  final (from, to) = _linesOf(text, selection);
  final head = selection.$2;
  final end = lineEnd(text, head);
  final below = end == text.length
      ? end
      : math.min(
          lineEnd(text, end + 1),
          end + 1 + head - lineStart(text, head),
        );
  final splices = [
    Splice(
      from > 0 ? from - 1 : from,
      from == 0 && to < text.length ? to + 1 : to,
      '',
    ),
  ];
  final at = mapPos(splices, below, after: false);
  return (splices: splices, selection: (at, at));
}

/// A new line below the cursor's, as far indented.
KeyEdit openLine(String text, Range selection) {
  final (from, to) = _inOrder(selection);
  final end = lineEnd(text, to);
  final spaces = ' ' * _indentOf(text, lineStart(text, end));
  final at = _dropsIndent(text, from, end) ? lineStart(text, from) : end;
  return (
    splices: [Splice(at, end, '\n$spaces')],
    selection: (at + 1 + spaces.length, at + 1 + spaces.length),
  );
}

/// Whether nothing but spaces stands before [at] in the line of [from].
/// Counted in letters of the text, as the old editor did: far down in a long
/// text the whole line must be empty.
bool _dropsIndent(String text, int from, int at) {
  final start = lineStart(text, from);
  final line = text.substring(start, lineEnd(text, from));
  return at > start &&
      at < start + 100 &&
      !line.substring(0, math.min(at, line.length)).contains(_word);
}

/// A plain new line, as far indented. Between two brackets it opens them, so
/// the cursor has a line of its own.
KeyEdit breakLine(String text, Range selection) {
  final (from, to) = _inOrder(selection);
  final spaces = ' ' * _indentOf(text, lineStart(text, from));
  final isPair =
      from == to &&
      from > 0 &&
      from < text.length &&
      const ['()', '[]', '{}'].contains(text.substring(from - 1, from + 1));
  final start = !isPair && _dropsIndent(text, from, from)
      ? lineStart(text, from)
      : from;
  // The spaces behind the cursor go. Those behind a selection stay when it
  // ends on another line, as in the old editor.
  final end = isPair || to > lineEnd(text, from)
      ? to
      : _spaces.matchAsPrefix(text.substring(0, lineEnd(text, to)), to)!.end;
  return (
    splices: [Splice(start, end, '\n$spaces${isPair ? '\n$spaces' : ''}')],
    selection: (start + 1 + spaces.length, start + 1 + spaces.length),
  );
}

/// Backspace in the spaces a line begins with goes back to a full step of
/// two. Null where it drops one letter, as everywhere else.
KeyEdit? deleteIndent(String text, int pos) {
  final start = lineStart(text, pos);
  final before = text.substring(start, pos);
  if (!before.endsWith(_indent) || before.trimLeft().isNotEmpty) return null;
  if (columnsOf(before).isOdd) return null;
  return (splices: [Splice(pos - 2, pos, '')], selection: (pos - 2, pos - 2));
}

/// The starts of the lines in [selection].
List<int> _starts(String text, Range selection) {
  final (from, to) = _linesOf(text, selection);
  return [
    from,
    for (var at = from; at < to; at++)
      if (text[at] == '\n') at + 1,
  ];
}

/// Puts two spaces before the selected lines.
KeyEdit indentLines(String text, Range selection) {
  final splices = [
    for (final at in _starts(text, selection)) Splice(at, at, _indent),
  ];
  return _behind(selection, splices);
}

/// Takes two of the spaces before the selected lines away.
KeyEdit unindentLines(String text, Range selection) {
  final splices = <Splice>[];
  for (final at in _starts(text, selection)) {
    final found = _spaces.matchAsPrefix(text.substring(at, lineEnd(text, at)))!;
    if (found.end == 0) continue;
    final old = found.group(0)!;
    final now = ' ' * math.max(0, columnsOf(old) - 2);
    var same = 0;
    while (same < old.length && same < now.length && old[same] == ' ') {
      same++;
    }
    splices.add(Splice(at + same, at + old.length, now.substring(same)));
  }
  return _behind(selection, splices);
}

/// Makes the selected lines a comment, or a comment plain text again.
KeyEdit commentLines(String text, Range selection) {
  final (from, to) = _linesOf(text, selection);
  final spaces = _spaces.matchAsPrefix(
    text.substring(from, lineEnd(text, from)),
  );
  return _comment(text, selection, (from + spaces!.end, to));
}

/// The same for no more than the selected words.
KeyEdit commentWords(String text, Range selection) =>
    _comment(text, selection, _inOrder(selection));

KeyEdit _comment(String text, Range selection, Range span) {
  final (from, to) = span;
  final before = text.substring(0, from).trimRight();
  final behind = _spaces.matchAsPrefix(text, to)!.end;
  final List<Splice> splices;
  if (before.endsWith(_open) && text.startsWith(_close, behind)) {
    // The signs stand around it.
    splices = [
      Splice(
        before.length - _open.length,
        before.length + (before.length < from ? 1 : 0),
        '',
      ),
      Splice(behind - (behind > to ? 1 : 0), behind + _close.length, ''),
    ];
  } else {
    final inner = text.substring(from, to);
    final start = from + _spaces.matchAsPrefix(inner)!.end + _open.length;
    final end = from + _spacesBehind.firstMatch(inner)!.start - _close.length;
    final isComment =
        text.startsWith(_open, start - _open.length) &&
        end >= from &&
        text.startsWith(_close, end) &&
        start <= to;
    splices = isComment
        ? [
            Splice(
              start - _open.length,
              start + (inner.startsWith(RegExp(r'\s'), start - from) ? 1 : 0),
              '',
            ),
            Splice(
              end - (inner.startsWith(RegExp(r'\s'), end - from - 1) ? 1 : 0),
              end + _close.length,
              '',
            ),
          ]
        : from == to
        ? [Splice(from, from, '$_open  $_close')]
        : [Splice(from, from, '$_open '), Splice(to, to, ' $_close')];
  }
  return _keeping(selection, splices);
}

/// Selects the whole lines.
KeyEdit selectLines(String text, Range selection) {
  final (from, to) = _linesOf(text, selection);
  return (splices: [], selection: (from, math.min(to + 1, text.length)));
}

/// Selects nothing, so the tools beside the selection go.
KeyEdit? dropSelection(String text, Range selection) =>
    selection.$1 == selection.$2
    ? null
    : (splices: [], selection: (selection.$2, selection.$2));

/// From a bracket to the one that belongs to it.
KeyEdit? jumpToBracket(String text, Range selection) {
  final head = selection.$2;
  for (final (pos, isForward) in [
    (head, false),
    (head, true),
    (head - 1, true),
    (head + 1, false),
  ]) {
    final end = _partnerOf(text, pos, isForward: isForward);
    if (end == null) continue;
    final start = isForward ? pos : pos - 1;
    final at = start == head ? end + 1 : end;
    return (splices: [], selection: (at, at));
  }
  return null;
}

/// The bracket that belongs to the one behind [pos], or before it.
int? _partnerOf(String text, int pos, {required bool isForward}) {
  final step = isForward ? 1 : -1;
  var depth = 0;
  for (
    var at = isForward ? pos : pos - 1;
    at >= 0 && at < text.length;
    at += step
  ) {
    final found = _brackets.indexOf(text[at]);
    if (found >= 0) depth += found.isEven == isForward ? 1 : -1;
    // The first letter is no bracket that opens this way.
    if (depth <= 0) return found >= 0 && depth == 0 ? at : null;
  }
  return null;
}
