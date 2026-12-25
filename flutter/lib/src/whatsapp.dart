/// Markdown as WhatsApp shows it.
///
/// WhatsApp knows only `*bold*`, `_italic_`, `~strike~`, code in three
/// backticks, `> ` quotes and plain lists. Pictures have no form there, so
/// they go, with the line they leave empty. At the end every mark goes that
/// the patterns did not pair up, so nothing raw reaches the chat.
library;

final _pictureLine = RegExp(r'^\s*(?:!\[[^\]]*\]\([^)]*\)\s*)+$');
final _fence = RegExp(r'^\s*```');
final _heading = RegExp(r'^\s{0,3}#{1,6}\s+(.*?)(?:\s+#+)?\s*$');
final _quote = RegExp(r'^(\s*)>\s?(.*)$');
final _starBullet = RegExp(r'^(\s*)\*(\s)');
final _rule = RegExp(r'^\s*([*_])(?:\s*\1){2,}\s*$');
final _code = RegExp(r'(`+)([\s\S]*?)\1');
final _link = RegExp(r'\[([^\]]*)\]\(([^)\s]*)[^)]*\)');
final _picture = RegExp(r' ?!\[[^\]]*\]\([^)]*\)');

/// The Markdown [markdown] in WhatsApp's own marks.
String toWhatsapp(String markdown) {
  final bold = _unused(markdown);
  final lines = markdown.split('\n');
  final out = <String>[];
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (_fence.hasMatch(line)) {
      out.add('```');
      for (i++; i < lines.length && !_fence.hasMatch(lines[i]); i++) {
        out.add(lines[i]);
      }
      out.add('```');
    } else if (!_pictureLine.hasMatch(line)) {
      out.add(_line(line, bold));
    } else if (_isBlank(out.lastOrNull) &&
        _isBlank(lines.elementAtOrNull(i + 1))) {
      // An empty line on both sides would leave a double gap.
      if (i + 1 < lines.length) {
        i++;
      } else if (out.isNotEmpty) {
        out.removeLast();
      }
    }
  }
  return _clean(out.join('\n')).replaceAll(RegExp(r'\n{3,}'), '\n\n');
}

bool _isBlank(String? line) => (line ?? '').trim().isEmpty;

/// A character that [text] does not have: it stands for bold while the
/// italic marks are changed.
String _unused(String text) {
  var code = 0xe000;
  while (text.contains(String.fromCharCode(code))) {
    code++;
  }
  return String.fromCharCode(code);
}

String _line(String line, String bold) {
  if (_rule.hasMatch(line)) return '---';
  if (_heading.firstMatch(line) case final heading?) {
    final words = _inline(
      heading[1]!,
      bold,
    ).replaceAll(RegExp(r'^\*+|\*+$'), '');
    return words.isEmpty ? '' : '*$words*';
  }
  if (_quote.firstMatch(line) case final quote?) {
    final rest = _line(quote[2]!, bold);
    return '${quote[1]}>${rest.isEmpty ? '' : ' $rest'}';
  }
  return _inline(
    line.replaceFirstMapped(_starBullet, (m) => '${m[1]}-${m[2]}'),
    bold,
  );
}

/// Code keeps its words; all between is changed.
String _inline(String line, String bold) => line.splitMapJoin(
  _code,
  onMatch: (m) => m[2]!.isEmpty ? '' : '```${m[2]}```',
  onNonMatch: (words) => _marks(words, bold),
);

String _marks(String words, String bold) {
  String around(String text, String pattern, String open, String close) =>
      text.replaceAllMapped(RegExp(pattern), (m) => '$open${m[1]}$close');
  var out = words.replaceAll(_picture, '').replaceAllMapped(_link, (m) {
    final (words, url) = (m[1]!, m[2]!);
    return words.isEmpty || words == url ? url : '$words ($url)';
  });
  out = around(out, r'\*\*\*(?=\S)(.+?)\*\*\*', '${bold}_', '_$bold');
  out = around(out, r'\*\*(?=\S)(.+?)\*\*', bold, bold);
  out = around(out, r'__(?=\S)(.+?)__', bold, bold);
  out = around(out, r'~~(?=\S)(.+?)~~', '~', '~');
  out = around(out, r'\*(?=\S)([^*]*?\S)\*', '_', '_');
  return out.replaceAll(bold, '*');
}

/// Drops what WhatsApp would show raw, until none is left.
String _clean(String text) {
  var (before, out) = ('', text);
  while (out != before) {
    before = out;
    out = out
        .replaceAll(RegExp(r'\*{2,}'), '*')
        .replaceAll(RegExp('_{2,}'), '_')
        .replaceAll(RegExp('~{2,}'), '~')
        .replaceAll(RegExp(r'!+\['), '[')
        .replaceAll(RegExp('^#+', multiLine: true), '');
  }
  return out;
}
