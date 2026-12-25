/// Which words of a Markdown text can become a link. Not those in or next to
/// a link or a picture, not where HTML begins, and not words that lie partly
/// in and partly outside of bold text, code, a paragraph and so on.
library;

import 'dart:math' as math;

import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/line_keys.dart';
import 'package:draft_studio_app/src/markdown_blocks.dart';

/// Whether the words at [range] of [text] can become a link.
bool canLink(String text, Range range) =>
    !_Spans(text).all.any((span) => span.stops(range));

/// How a [_Span] stops a link.
enum _Kind {
  /// Only at its edges.
  plain,

  /// A link or a picture: also in and next to it.
  link,

  /// Also when the words begin in it.
  html,
}

/// A stretch of the text with a meaning; [open] and [close] letters at its
/// ends are its signs.
class _Span {
  const new(
    this.from,
    this.to, {
    this.kind = _Kind.plain,
    this.open = 0,
    this.close = 0,
  });

  final int from;
  final int to;
  final _Kind kind;
  final int open;
  final int close;

  bool stops(Range range) {
    final (start, end) = range;
    if (kind == _Kind.link) return from <= end && start <= to;
    if (kind == _Kind.html && from <= start && start < to) return true;
    if (to <= start || from >= end || (from < start && to > end)) return false;
    // All words between the signs are as good as the whole.
    final (first, last) = (from + open, to - close);
    return (start < first || end > last) && (first < start || last > end);
  }
}

const _space = r'[ \t\n\r]';
final _spaces = RegExp('$_space*');
final _itemSign = RegExp(r'\s*([-+*]|\d+[.)])');
final _info = RegExp(r'[ \t\r]*(.*[^ \t\r\n])');
final _run = RegExp('#+|`+|~+|=+|-+');
final _headingEnd = RegExp(r'(?<=[ \t\r])#+(?=[ \t\r]*$)');

/// All spans of a text.
class _Spans {
  new(this._text) {
    _read(readBlocks(_text));
  }

  final String _text;
  final List<_Span> all = [];

  void _add(int from, int to, {int open = 0, int close = 0}) => all.addAll([
    _Span(from, to, open: open, close: close),
    if (open > 0) _Span(from, from + open),
    if (close > 0) _Span(to - close, to),
  ]);

  void _read(Block block) {
    block.children.forEach(_read);
    final Block(:kind, :from, :to, :mark, :starts) = block;
    switch (kind) {
      case BlockKind.document:
        break;
      case BlockKind.quote:
        final sign = mark == to ? 1 : 0;
        _add(from, to, open: sign, close: sign);
      case BlockKind.item:
        final sign = _itemSign.matchAsPrefix(_text, from)!;
        _add(from, to);
        _add(sign.end - sign.group(1)!.length, sign.end);
      case BlockKind.bullets || BlockKind.numbers || BlockKind.rule:
        _add(from, to);
      case BlockKind.html:
        final isCommand = _text.startsWith('<?', from);
        all.add(_Span(from, to, kind: isCommand ? _Kind.link : _Kind.html));
      case BlockKind.code:
        _add(from, to);
        _code([
          for (final start in starts)
            if (start <= to) start,
        ], areBlanksCode: false);
      case BlockKind.fence:
        final sign = _run.matchAsPrefix(_text, from)!.end;
        final info = _info.matchAsPrefix(_text, sign);
        if (info != null) _add(info.end - info.group(1)!.length, info.end);
        _signed(from, to, sign, mark == 0 ? null : mark);
        _code(starts.sublist(1, starts.length - (mark == 0 ? 0 : 1)));
      case BlockKind.heading:
        final sign = _run.matchAsPrefix(_text, from)!.end;
        final line = _text.substring(from, to);
        final end = switch (_headingEnd.firstMatch(line)) {
          null => null,
          final found => from + found.start,
        };
        _signed(from, to, sign, end);
        if (sign < (end ?? to)) {
          _words(_text.substring(sign + 1, end ?? to), sign + 1);
        }
      case BlockKind.leaf:
        _paragraph(block);
    }
  }

  /// A block with signs up to [first] and, when it has them, at [last].
  void _signed(int from, int to, int first, int? last) {
    final end = last == null ? null : _run.matchAsPrefix(_text, last)!.end;
    if (end == to) {
      return _add(from, to, open: first - from, close: to - last!);
    }
    _add(from, to);
    _add(from, first);
    if (end != null) _add(last!, end);
  }

  /// The code that begins at [starts], a line each; the signs of the blocks
  /// around cut it in pieces.
  void _code(List<int> starts, {bool areBlanksCode = true}) {
    final pieces = <Range>[];
    void add(int from, int to) {
      if (from == to) return;
      if (pieces.lastOrNull case (final first, final last) when last == from) {
        pieces.last = (first, to);
      } else {
        pieces.add((from, to));
      }
    }

    for (final start in starts) {
      final line = lineStart(_text, start);
      final end = lineEnd(_text, start);
      if (start != starts.first) add(line - 1, line);
      if (areBlanksCode || _spaces.matchAsPrefix(_text, start)!.end < end) {
        add(start, end);
      }
    }
    for (final (from, to) in pieces) {
      _add(from, to);
    }
  }

  /// Plain words, perhaps with a line below that makes them a heading, and
  /// with addresses of links before them.
  void _paragraph(Block block) {
    final Block(from: offset, :to, :mark, :starts) = block;
    final words = StringBuffer(_text.substring(offset, lineEnd(_text, offset)));
    for (final start in starts.skip(1)) {
      // The signs of a quotation are no words.
      final line = lineStart(_text, start);
      words
        ..write('\n')
        ..write(' ' * (start - line))
        ..write(_text.substring(start, lineEnd(_text, start)));
    }
    var text = '$words';
    if (mark > 0) {
      text = text.substring(0, lineStart(_text, mark) - 1 - offset);
      _add(mark, _run.matchAsPrefix(_text, mark)!.end);
    }
    var from = 0;
    for (int? end; (end = _referenceEnd(text, from)) != null;) {
      all.add(_Span(offset + from, offset + end!, kind: _Kind.link));
      from = _spaces.matchAsPrefix(text, end)!.end;
      if (from == text.length) return;
    }
    _add(offset + from, to);
    _words(text.substring(from), offset + from);
  }

  void _words(String text, int offset) => _Words(text, (span) {
    final _Span(:from, :to, :kind, :open, :close) = span;
    if (kind == _Kind.plain) {
      _add(from + offset, to + offset, open: open, close: close);
    } else {
      all.add(_Span(from + offset, to + offset, kind: kind));
    }
  }).read();
}

const _title =
    r'''"(?:\\[^]|[^"\\])*"|'(?:\\[^]|[^'\\])*'|\((?:\\[^]|[^)\\])*\)''';
const _labelText = r'(?:\\[^]|[^\[\]\\])*\]';
final _titled = RegExp(_title);
final _label = RegExp(r'\[' + _labelText);
final _reference = RegExp(
  r'\[(?!'
  '$_space'
  r'*\])'
  '$_labelText:$_space*',
);
final _referenceRest = RegExp(
  '(?:$_space+(?:$_title))?'
  r'[ \t\r]*(?=\n|$)',
);
final _pointed = RegExp(r'<(?:[^<>\n]|(?<=\\)[<>])*(?<!\\)>');
final _letter = RegExp(r'\\?[^ \t\n\r]');

/// Where the `[name]: address` that begins at [from] ends.
int? _referenceEnd(String text, int from) {
  final name = _reference.matchAsPrefix(text, from);
  final address = name == null ? null : _addressEnd(text, name.end);
  return address == null
      ? null
      : _referenceRest.matchAsPrefix(text, address)?.end;
}

/// Where the address of a link that begins at [from] ends.
int? _addressEnd(String text, int from) {
  if (text.startsWith('<', from)) {
    return _pointed.matchAsPrefix(text, from)?.end;
  }
  var (at, depth) = (from, 0);
  for (final part in _letter.allMatches(text, from)) {
    final letter = part.group(0)!;
    if (part.start > at || (letter == ')' && depth == 0)) break;
    if (letter == '(') depth++;
    if (letter == ')') depth--;
    at = part.end;
  }
  return at == from ? null : at;
}

/// What stands for itself inside of words, the first match counts.
final List<(RegExp, _Kind)> _tokens = [
  (
    RegExp(
      r"<(?:[a-z][-\w+.]+:[^\s>]+|[a-z\d.!#$%&'*+/=?^_`{|}~-]+@[a-z\d]"
      r'(?:[a-z\d-]{0,61}[a-z\d])?(?:\.[a-z\d](?:[a-z\d-]{0,61}[a-z\d])?)*)>'
      r'|<\?[^]*?\?>',
      caseSensitive: false,
    ),
    _Kind.link,
  ),
  (
    RegExp(
      r'\\[!-/:-@\[-`{-~\n]| {2,}\n|<!--(?:-?>|[^]*?-->)|'
      r'&(?=[^;]{1,29};)(?:#\d+|#x[a-f\d]+|\w+);',
      caseSensitive: false,
    ),
    _Kind.plain,
  ),
  (
    RegExp(
      r'<(?:![A-Z][^]*?>|!\[CDATA\[[^]*?\]\]>|/[a-zA-Z][\w-]*\s*>|'
      r'[a-zA-Z][\w-]*(?:\s+[a-zA-Z:_][\w\-.:]*(?:\s*=\s*'
      r'''(?:[^\s"'=<>`]+|'[^']*'|"[^"]*"))?)*\s*/?>)''',
    ),
    _Kind.html,
  ),
];
final _codeWords = RegExp(r'(?<!`)(`+)(?!`)[^]*?(?<!`)\1(?!`)');
final _stars = RegExp(r'_+|\*+');
final _punctuation = RegExp(r'[\p{S}\p{P}]', unicode: true);
final _edge = RegExp(r'\s|^$');

/// A sign that may begin or end bold words, or begin a link.
class _Sign {
  new(
    this.letter,
    this.from,
    this.to, {
    this.canOpen = true,
    this.canClose = false,
  }) : size = to - from;

  final String letter;
  int from;
  int to;
  bool canOpen;
  final bool canClose;

  /// How long it was before a part of it was used.
  final int size;

  bool get isLink => letter == '[' || letter == '!';
}

/// Finds the spans inside the words of one block.
class _Words {
  new(this._text, this._add);

  final String _text;
  final void Function(_Span span) _add;

  /// The signs without a partner so far.
  final List<_Sign> _signs = [];

  void read() {
    for (var at = 0; at < _text.length;) {
      at = _token(at) ?? at + 1;
    }
    _pair(0);
  }

  /// Reads what begins at [at] and says where it ends.
  int? _token(int at) {
    for (final (pattern, kind) in _tokens) {
      if (pattern.matchAsPrefix(_text, at)?.end case final end?) {
        _add(_Span(at, end, kind: kind));
        return end;
      }
    }
    if (_codeWords.matchAsPrefix(_text, at) case final code?) {
      final size = code.group(1)!.length;
      _add(_Span(at, code.end, open: size, close: size));
      return code.end;
    }
    final letter = _text[at];
    if (letter == ']') return _link(at);
    final sign = _stars.matchAsPrefix(_text, at) == null
        ? _linkSign(letter, at)
        : _star(letter, at);
    if (sign != null) _signs.add(sign);
    return sign?.to;
  }

  _Sign? _linkSign(String letter, int at) => switch (letter) {
    '[' => _Sign(letter, at, at + 1),
    '!' when _text.startsWith('[', at + 1) => _Sign(letter, at, at + 2),
    _ => null,
  };

  _Sign _star(String letter, int at) {
    final end = _stars.matchAsPrefix(_text, at)!.end;
    final before = _text.substring(math.max(0, at - 1), at);
    final after = _text.substring(end, math.min(_text.length, end + 1));
    final (isEdgeBefore, isEdgeAfter) = (
      _edge.hasMatch(before),
      _edge.hasMatch(after),
    );
    final (isSignBefore, isSignAfter) = (
      _punctuation.hasMatch(before),
      _punctuation.hasMatch(after),
    );
    final opens =
        !isEdgeAfter && (!isSignAfter || isEdgeBefore || isSignBefore);
    final closes =
        !isEdgeBefore && (!isSignBefore || isEdgeAfter || isSignAfter);
    final isStar = letter == '*';
    return _Sign(
      letter,
      at,
      end,
      canOpen: opens && (isStar || !closes || isSignBefore),
      canClose: closes && (isStar || !opens || isSignAfter),
    );
  }

  /// Makes pairs of the signs from the one with index [first] on.
  void _pair(int first) {
    for (var i = first; i < _signs.length; i++) {
      final close = _signs[i];
      if (!close.canClose) continue;
      final j = _signs.sublist(first, i).lastIndexWhere((open) {
        final sizes = [open.size, close.size];
        return open.canOpen &&
            open.letter == close.letter &&
            !((close.canOpen || open.canClose) &&
                (open.size + close.size) % 3 == 0 &&
                sizes.any((size) => size % 3 != 0));
      });
      if (j < 0) continue;
      final open = _signs[first + j];
      final size = [
        2,
        open.to - open.from,
        close.to - close.from,
      ].reduce(math.min);
      open.to -= size;
      close.from += size;
      _add(_Span(open.to, close.from, open: size, close: size));
      final isUsedUp = open.from == open.to;
      final next = first + j + (isUsedUp ? 0 : 1);
      _signs.removeRange(next, close.from == close.to ? i + 1 : i);
      i = next - 1;
    }
  }

  /// Ends a link or a picture with the `]` at [at], when one is open.
  int? _link(int at) {
    final index = _signs.lastIndexWhere((sign) => sign.isLink);
    if (index < 0) return null;
    final sign = _signs[index];
    final isEmpty = _spaces.matchAsPrefix(_text, sign.to)!.end == at;
    if (!sign.canOpen ||
        (isEmpty && !_text.startsWith(RegExp(r'[(\[]'), at + 1))) {
      _signs.removeAt(index);
      return null;
    }
    _pair(index + 1);
    _signs.length = index;
    // No link holds another one; a picture may hold one.
    if (sign.letter == '[') {
      for (final other in _signs) {
        if (other.letter == '[') other.canOpen = false;
      }
    }
    final end = _linkEnd(at + 1);
    _add(_Span(sign.from, end, kind: _Kind.link));
    return end;
  }

  /// Where the address or the name behind the words of a link ends; it may
  /// have none.
  int _linkEnd(int from) {
    if (!_text.startsWith('(', from)) {
      return _label.matchAsPrefix(_text, from)?.end ?? from;
    }
    int skip(int at) => _spaces.matchAsPrefix(_text, at)!.end;
    var at = skip(from + 1);
    if (_addressEnd(_text, at) case final address?) {
      at = skip(address);
      final title = at == address ? null : _titled.matchAsPrefix(_text, at);
      if (title != null) at = skip(title.end);
    }
    return _text.startsWith(')', at) ? at + 1 : from;
  }
}
