/// A proposal never loses an image the span held (kuhy, 2026-11-27: the answer
/// cut the old shots).
///
/// Claude rewrites a guide step and plans a new screenshot for it, so the old
/// image line is missing from its replacement. When that shot is then dropped,
/// the step ends up with no picture at all. [restore] puts back every old image
/// line the answer lacks, unless a new shot took its place or the instruction
/// asked to remove images.
///
/// Matching works on whole lines against each baseline text (the span, a
/// pending replacement being revised): a line diff gives the changed hunks, and
/// inside a hunk the n-th missing old image pairs with the n-th marker line
/// (`[[[IMG:key]]]`). A paired marker that resolved replaces the old image; an
/// unresolved one becomes the old image's markdown; an old image with no marker
/// left in its hunk is put back after the hunk. An image counts as kept when
/// its target is anywhere in the answer, whatever its alt text says. Only
/// images alone on a line are tracked.
library;

import 'package:draft_studio_server/src/sequence_matcher.dart';

const _image = r'!\[[^\]]*\]\(\s*([^)\s]+)[^)]*\)';
final _imageAny = RegExp(_image);
final _imageLine = RegExp('^$_image\$');
final _markerLine = RegExp(r'^\s*\[\[\[\s*IMG\s*:([^\]\n]*)\]\]\]\s*$');

/// A removal verb and an image noun, both: "remove the filler words" does not
/// license cutting a picture.
final _removeWord = RegExp(
  r'(?<![\p{L}\p{N}_])(remove|delete|drop|usu[nń][\p{L}\p{N}_]*|'
  r'skasuj[\p{L}\p{N}_]*|wyrzu[cć][\p{L}\p{N}_]*)(?![\p{L}\p{N}_])',
  caseSensitive: false,
  unicode: true,
);
final _picture = RegExp(
  '(image|screenshot|picture|photo|figure|zdj[eę]|obraz|zrzut|grafik|screen)',
  caseSensitive: false,
  unicode: true,
);

/// Not a valid capture name, so it never collides with Claude's keys.
String _keptKey(int n) => '~kept-$n';

/// The link target of a line that is only an image, else null.
String? _target(String line) => _imageLine.firstMatch(line.trim())?[1];

/// Whether kuhy's instruction explicitly asks to remove images.
bool asksRemoval(String instruction) =>
    _removeWord.hasMatch(instruction) && _picture.hasMatch(instruction);

/// [lines] with each marker key inserted at its position, set off by blank
/// lines.
List<String> _place(List<String> lines, Map<int, List<String>> at) {
  final out = <String>[];
  for (var pos = 0; pos <= lines.length; pos++) {
    if (at[pos] case final keys?) {
      final before = out.lastOrNull ?? '';
      final after = pos < lines.length ? lines[pos] : '';
      final parts = <String>[];
      for (final (n, key) in keys.indexed) {
        if (n > 0 || before.trim().isNotEmpty) parts.add('');
        parts.add('[[[IMG:$key]]]');
      }
      if (after.trim().isNotEmpty) parts.add('');
      out.addAll(parts);
    }
    if (pos < lines.length) out.add(lines[pos]);
  }
  return out;
}

/// The [answer] with markers for the images to put back, and the image markdown
/// of each marker key.
///
/// [done] holds the keys whose new shot exists. Pass the result's map to the
/// substitution next to [done].
(String, Map<String, String>) restore(
  String answer,
  Iterable<String> baselines,
  String instruction,
  Map<String, String> done,
) {
  if (asksRemoval(instruction)) return (answer, {});
  final now = answer.split('\n');
  final kept = {for (final m in _imageAny.allMatches(answer)) m[1]!};
  final extra = <String, String>{};
  final taken = <String>{};
  final at = <int, List<String>>{};
  final ids = <String, int>{};
  List<int> numbers(List<String> lines) => [
    for (final line in lines) ids.putIfAbsent(line, () => ids.length),
  ];
  for (final base in {...baselines}) {
    final old = base.split('\n');
    for (final edit in edits(numbers(old), numbers(now))) {
      final lost = <(String, String)>[
        for (final line in old.sublist(edit.oldStart, edit.oldEnd))
          if (_target(line) case final target? when !kept.contains(target))
            (target, line.trim()),
      ];
      final free = <String>[
        for (final line in now.sublist(edit.newStart, edit.newEnd))
          if (_markerLine.firstMatch(line)?[1]?.trim() case final key?
              when !taken.contains(key))
            key,
      ];
      for (final (n, (target, markdown)) in lost.indexed) {
        kept.add(target);
        if (n < free.length) {
          taken.add(free[n]);
          if (!done.containsKey(free[n])) extra[free[n]] = markdown;
          continue;
        }
        final key = _keptKey(extra.length);
        extra[key] = markdown;
        (at[edit.newEnd] ??= []).add(key);
      }
    }
  }
  return (_place(now, at).join('\n'), extra);
}
