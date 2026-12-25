/// Image links in draft markdown, checked against the files the draft really
/// holds.
///
/// kuhy (2026-11-27): "fake images are worse than no image at all". Two gates
/// use this: a Claude answer has such links stripped before the page sees it
/// (the rest of the answer stays), and approval refuses (so Gmail and PDF
/// refuse to export) while the text links a missing asset. kuhy's own links are
/// never stripped: Claude may only ADD links to stored assets, and kuhy's edits
/// always win.
library;

import 'package:draft_studio_server/src/errors.dart';

/// Any link or image target under assets/.
final _assetTarget = RegExp(r'\]\(\s*<?(?:\./)?assets/([^)\s>]*)');

/// Any image source.
final _imageSrc = RegExp(r'!\[[^\]\n]*\]\(\s*<?([^)\s>]*)');
final _assetPrefix = RegExp(r'^(?:\./)?assets/');

/// One whole link or image, title included: what the stripper cuts.
final _token = RegExp(
  r'(!?)\[([^\]\n]*)\]\(\s*<?([^)\s>]*)>?'
  '(?:\\s+(?:"[^"\\n]*"|\'[^\'\\n]*\'))?\\s*\\)',
);

/// What is left of a line that held only links: blanks, a bullet or a quote.
final _bare = RegExp(r'^\s*(?:[-*+>]|\d+[.)])?\s*$');
const _noSpaceBefore = '.,;:!?)]';

/// Claude's text links an image the stripper could not cut cleanly: the whole
/// answer is dropped.
class LinkError extends ValueError {
  /// Refuses the answer because of [message].
  const new([super.message]);
}

List<String> _targetsOf(RegExp pattern, String text) => [
  for (final match in pattern.allMatches(text)) match[1]!,
];

/// Names linked as `assets/<name>` that are not in [stored], once each, in text
/// order. A name the store could never hold (bad charset, `..`) counts too.
List<String> missingAssets(String text, Iterable<String> stored) {
  final have = stored.toSet();
  return [
    ...{
      for (final name in _targetsOf(_assetTarget, text))
        if (!have.contains(name)) name,
    },
  ];
}

List<String> _foreign(String text) => [
  for (final src in _targetsOf(_imageSrc, text))
    if (!src.startsWith(_assetPrefix)) src,
];

/// Everything Claude may not write: missing assets plus any image whose source
/// is not an asset.
List<String> inventedImages(String text, Iterable<String> stored) => [
  ...{...missingAssets(text, stored), ..._foreign(text)},
];

/// One spelling per target: `./assets/x` and `assets/x` are the same file.
String _key(String src) => src.startsWith(_assetPrefix) && src.startsWith('./')
    ? src.substring(2)
    : src;

/// Every link and image target in kuhy's own text.
Set<String> _targets(String text) => {
  for (final name in _targetsOf(_assetTarget, text)) 'assets/$name',
  for (final src in _targetsOf(_imageSrc, text)) _key(src),
};

/// Targets Claude may not link, minus kuhy's own.
List<String> _unallowed(String text, Set<String> stored, Set<String> ok) => [
  for (final key in {
    for (final name in missingAssets(text, stored)) 'assets/$name',
    ..._foreign(text),
  })
    if (!ok.contains(key)) key,
];

String _trimStart(String text) => text.replaceFirst(RegExp(r'^[ \t]+'), '');

/// Joins the two sides of a removed link with one space at most; also says
/// where to read on.
(String, int) _cut(String left, String right) {
  var head = left;
  // At the start of the line the indentation stays.
  if (left.trim().isNotEmpty) {
    head = left.replaceFirst(RegExp(r'[ \t]+$'), '');
    final tail = _trimStart(right);
    if (tail.isNotEmpty &&
        !_noSpaceBefore.contains(tail[0]) &&
        !head.endsWith('(') &&
        !head.endsWith('[')) {
      head += ' ';
    }
  }
  return (head + _trimStart(right), head.length);
}

/// [line] without its invented links; each removed one goes to [out].
String _stripLine(
  String line,
  Set<String> ok,
  Set<String> stored,
  List<String> out,
) {
  var rest = line;
  var pos = 0;
  while (true) {
    final match = _token.allMatches(rest, pos).firstOrNull;
    if (match == null) return rest;
    final (bang, words, src) = (match[1]!, match[2]!, match[3]!);
    final key = _key(src);
    final asset = src.startsWith(_assetPrefix);
    final kept =
        ok.contains(key) ||
        (asset && stored.contains(key.substring('assets/'.length)));
    final before = rest.substring(0, match.start);
    final after = rest.substring(match.end);
    if (kept || !(bang.isNotEmpty || asset)) {
      pos = match.end;
    } else if (bang.isNotEmpty || words.isEmpty) {
      out.add(match[0]!);
      (rest, pos) = _cut(before, after);
    } else {
      // A plain link to a missing asset keeps its words.
      out.add(match[0]!);
      (rest, pos) = ('$before$words$after', match.start + words.length);
    }
  }
}

/// The end of the run of blank and dropped lines that starts at [at].
int _runEnd(List<String?> lines, int at) {
  var end = at;
  while (end < lines.length && (lines[end] ?? '').trim().isEmpty) {
    end++;
  }
  return end;
}

/// Removes the dropped lines (null) with the blank lines that only separated
/// them.
List<String> dropLines(List<String?> lines) {
  final out = <String>[];
  var i = 0;
  while (i < lines.length) {
    final j = _runEnd(lines, i);
    if (j == i) {
      out.add(lines[i] ?? '');
      i++;
      continue;
    }
    final run = lines.sublist(i, j);
    final first = run.indexOf(null);
    if (first < 0) {
      out.addAll(run.nonNulls);
    } else {
      final before = first;
      final after = run.length - run.lastIndexOf(null) - 1;
      // At the end only the text's own trailing blanks stay; at the start its
      // leading ones.
      final keep = j == lines.length
          ? after
          : i == 0
          ? before
          : (before > after ? before : after);
      out.addAll(List.filled(keep, ''));
    }
    i = j;
  }
  return out;
}

/// [text] without the links Claude made up, and the removed links in order.
///
/// Invented: an image whose source is not a stored asset, or any link to a
/// missing asset, unless the same target appears in [kuhy] (his span, his
/// brief, the pending replacement being revised). A line holding nothing but
/// such links goes, with its blank separator; inline the spaces close up.
/// Fails closed with [LinkError] when an invented link survives the cut.
(String, List<String>) stripInvented(
  String text,
  Iterable<String> stored, {
  String kuhy = '',
}) {
  final have = stored.toSet();
  final ok = _targets(kuhy);
  final stripped = <String>[];
  final lines = <String?>[];
  for (final line in text.split('\n')) {
    final before = stripped.length;
    final clean = _stripLine(line, ok, have, stripped);
    final gone = stripped.length > before && _bare.hasMatch(clean);
    lines.add(gone ? null : clean);
  }
  final out = stripped.isEmpty ? text : dropLines(lines).join('\n');
  final left = _unallowed(out, have, ok);
  if (left.isNotEmpty) {
    throw LinkError('links images the draft does not hold: $left');
  }
  return (out, stripped);
}
