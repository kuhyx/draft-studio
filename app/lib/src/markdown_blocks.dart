/// Which list, quotation or code a place in a Markdown text belongs to. The
/// keys of the text field need no more than that, so there is no bold text
/// and no links in here.
library;

import 'package:draft_studio_app/src/markdown_html.dart';

/// What a [Block] is.
enum BlockKind {
  /// The whole text.
  document,

  /// A quotation, `> `.
  quote,

  /// A list with `-`, `+` or `*`.
  bullets,

  /// A list with numbers.
  numbers,

  /// One item of a list.
  item,

  /// Code between two fences.
  fence,

  /// HTML, or a comment.
  html,

  /// Code without fences, four columns in.
  code,

  /// A heading, `# `.
  heading,

  /// A line across the page.
  rule,

  /// Any other text: a paragraph, or a heading with a line below it.
  leaf,
}

/// A stretch of the text that belongs together.
class Block {
  /// Starts at [from], inside [parent].
  new(this.kind, this.from, this.to, {this.parent, this.mark = 0}) {
    parent?.children.add(this);
  }

  /// What it is.
  final BlockKind kind;

  /// Its first letter.
  final int from;

  /// Behind its last letter.
  int to;

  /// The block around it.
  final Block? parent;

  /// The blocks in it.
  final List<Block> children = [];

  /// A list: its sign. An item: how far its text is indented. A quotation:
  /// where its last `>` without words ends. A leaf: where the line below the
  /// heading begins. A fence: where the last one begins.
  int mark;

  /// Where the words begin on each line, behind the signs of the blocks
  /// around; only a block without others in it has them.
  final List<int> starts = [];

  /// This block and all around it, from the inside out.
  Iterable<Block> get chain sync* {
    for (Block? at = this; at != null; at = at.parent) {
      yield at;
    }
  }

  /// The innermost block that has the letter before [pos].
  Block at(int pos) {
    for (final child in children) {
      if (child.from < pos && pos <= child.to) return child.at(pos);
    }
    return this;
  }
}

/// How wide the first [length] letters of [text] are; a tab goes to the next
/// fourth column.
int columnsOf(String text, [int? length]) =>
    _columns(text, 0, length ?? text.length, 0);

int _columns(String text, int from, int to, int column) {
  var out = column;
  for (var at = from; at < to; at++) {
    out += text[at] == '\t' ? 4 - out % 4 : 1;
  }
  return out;
}

/// One line while it is read, behind the signs of the blocks it is in.
class _Line {
  new(this.start, this.text) {
    _forward();
  }

  final int start;
  final String text;

  /// Where the innermost block's content starts, as letter and as column.
  int base = 0;
  int baseColumn = 0;

  /// The first letter that is no space, as letter and as column.
  int pos = 0;
  int column = 0;

  int get end => start + text.length;
  bool get isBlank => pos == text.length;
  String get rest => text.substring(pos);

  /// Indented code starts four columns in.
  bool get isCode => column >= baseColumn + 4;

  int _skip(int from) {
    var at = from;
    while (at < text.length && _spaces.contains(text[at])) {
      at++;
    }
    return at;
  }

  void _forward() {
    pos = _skip(base);
    column = _columns(text, base, pos, baseColumn);
  }

  void moveTo(int letter) {
    baseColumn = _columns(text, pos, letter, column);
    base = letter;
    _forward();
  }

  void moveToColumn(int goal) {
    base = 0;
    for (var at = 0; base < text.length && at < goal; base++) {
      at = _columns(text, base, base + 1, at);
    }
    baseColumn = goal;
    _forward();
  }

  /// The column where an item's text starts behind its sign of [size].
  int indentAfter(int size) {
    final behind = _columns(text, pos, pos + size, column);
    final next = _skip(pos + size);
    final indent = _columns(text, pos + size, next, behind);
    return indent >= behind + 5 || next == text.length ? behind + 1 : indent;
  }
}

const _spaces = ' \t\n\r';
final _bullet = RegExp(r'[-+*](?=\s|$)');
final _number = RegExp(r'\d{1,9}[.)](?=\s|$)');
final _rule = RegExp(r'([-*_])\s*(?:\1\s*){2,}$');
final _heading = RegExp(r'#{1,6}(?=\s|$)');
final _underline = RegExp(r'(?:-+|=+)\s*$');
final _fence = RegExp(r'`{3,}(?=[^`]*$)|~{3,}');

/// Reads [text] in one go.
Block readBlocks(String text) => _Reader(text).read();

class _Reader {
  new(String text)
    : _text = text,
      _root = Block(BlockKind.document, 0, text.length);

  final String _text;
  final Block _root;

  /// The open blocks, from the outside in.
  late final List<Block> _open = [_root];

  /// The open paragraph, fenced or indented code.
  Block? _leaf;

  /// What opened [_leaf] when it is code: the fence, or nothing.
  String? _code;

  /// The last line of [_leaf] when it is HTML.
  RegExp? _htmlEnd;

  Block read() {
    var start = 0;
    for (final text in _text.split('\n')) {
      final line = _Line(start, text);
      final depth = _follow(line);
      if (!_goesOn(line, depth)) {
        _open.length = depth;
        if (!line.isBlank) {
          _start(line);
        } else if (_open.last.kind == BlockKind.quote && text.endsWith('>')) {
          _open.last.mark = line.end;
        }
      }
      start += text.length + 1;
    }
    _close(_root);
    return _root;
  }

  /// Every block ends no sooner than what is in it.
  int _close(Block block) {
    for (final child in block.children) {
      final end = _close(child);
      if (end > block.to) block.to = end;
    }
    return block.to;
  }

  /// How many of the open blocks [line] still belongs to.
  int _follow(_Line line) {
    var depth = 1;
    while (depth < _open.length && _isIn(line, depth)) {
      depth++;
    }
    return depth;
  }

  bool _isIn(_Line line, int depth) {
    final block = _open[depth];
    switch (block.kind) {
      case BlockKind.quote:
        if (line.isBlank || line.text[line.pos] != '>') return false;
        line.moveTo(line.pos + 1 + _space(line, line.pos + 1));
        block.to = line.end;
        return true;
      case BlockKind.item:
        if (line.isBlank
            ? block.children.isEmpty
            : line.column < line.baseColumn + block.mark) {
          return false;
        }
        line.moveToColumn(line.baseColumn + block.mark);
        return true;
      case _:
        if (line.isBlank) return true;
        if (depth + 1 < _open.length &&
            line.column >= _open[depth + 1].mark + line.baseColumn) {
          return true;
        }
        return !line.isCode && _listSign(line, block.kind) == block.mark;
    }
  }

  static int _space(_Line line, int at) =>
      at < line.text.length && _spaces.contains(line.text[at]) ? 1 : 0;

  /// The sign of the list of [kind] that [line] has an item of.
  static int? _listSign(_Line line, BlockKind kind) {
    final isBullet = kind == BlockKind.bullets;
    if (isBullet && _rule.matchAsPrefix(line.text, line.pos) != null) {
      return null;
    }
    return (isBullet ? _bullet : _number)
        .matchAsPrefix(line.text, line.pos)
        ?.group(0)!
        .codeUnits
        .last;
  }

  /// Whether [line] is part of the open leaf.
  bool _goesOn(_Line line, int depth) {
    final leaf = _leaf;
    if (leaf == null) return false;
    final isInside = depth == _open.length;
    final htmlEnd = _htmlEnd;
    if (htmlEnd != null) {
      if (!isInside ||
          (htmlEnd == blankLine && blankLine.hasMatch(line.text))) {
        _leaf = _htmlEnd = null;
        return false;
      }
      leaf
        ..to = line.end
        ..starts.add(line.start + line.base);
      if (htmlEnd.hasMatch(line.text)) _leaf = _htmlEnd = null;
      return true;
    }
    final isMore = switch (_code) {
      null =>
        !line.isBlank && (line.isCode || !_breaks(line, isInside: isInside)),
      '' => isInside && (line.isBlank || line.isCode),
      _ => isInside,
    };
    if (!isMore) {
      _leaf = null;
      return false;
    }
    if (_code != '' || !line.isBlank) leaf.to = line.end;
    if (_code == '' && line.isCode) line.moveToColumn(line.baseColumn + 4);
    leaf.starts.add(line.start + line.base);
    final isEnd = switch (_code) {
      null =>
        isInside &&
            !line.isCode &&
            _underline.matchAsPrefix(line.text, line.pos) != null,
      '' => false,
      final fence => !line.isCode && _closes(line, fence),
    };
    if (isEnd) {
      _leaf = null;
      leaf.mark = line.start + line.pos;
    }
    return true;
  }

  static bool _closes(_Line line, String fence) {
    final rest = line.rest.trimRight();
    return rest.length >= fence.length &&
        rest.split('').every((letter) => letter == fence[0]);
  }

  /// Whether [line] ends the paragraph above it. A heading's underline does
  /// not, but only [isInside] the same block it is one.
  bool _breaks(_Line line, {required bool isInside}) {
    if (line.text[line.pos] == '>' ||
        _heading.matchAsPrefix(line.text, line.pos) != null ||
        _fence.matchAsPrefix(line.text, line.pos) != null ||
        htmlEnd(line.text, line.pos, isBehindWords: true) != null) {
      return true;
    }
    if (_rule.matchAsPrefix(line.text, line.pos) != null) {
      return !isInside || _underline.matchAsPrefix(line.text, line.pos) == null;
    }
    for (final (kind, sign) in [
      (BlockKind.bullets, _bullet),
      (BlockKind.numbers, _number),
    ]) {
      final found = sign.matchAsPrefix(line.text, line.pos)?.group(0);
      if (found == null) continue;
      if (_open.any((block) => block.kind == kind)) return true;
      // In plain text only a real first item starts a list.
      return line._skip(line.pos + found.length) < line.text.length &&
          (kind == BlockKind.bullets || found.substring(0, 1) == '1') &&
          (kind == BlockKind.bullets || found.length == 2);
    }
    return false;
  }

  /// Opens the blocks that begin on [line].
  void _start(_Line line) {
    Block open(BlockKind kind, int mark) {
      final block = Block(
        kind,
        line.start + (kind == BlockKind.quote ? line.pos : line.base),
        line.end,
        parent: _open.last,
        mark: mark,
      );
      _open.add(block);
      return block;
    }

    void leaf(
      String? code, {
      bool isOpen = true,
      BlockKind kind = BlockKind.leaf,
    }) {
      final from = line.start + (kind == BlockKind.code ? line.base : line.pos);
      final block = Block(kind, from, line.end, parent: _open.last)
        ..starts.add(from);
      _leaf = isOpen ? block : null;
      _code = code;
    }

    while (!line.isBlank) {
      if (line.isCode) {
        line.moveToColumn(line.baseColumn + 4);
        return leaf('', kind: BlockKind.code);
      }
      if (_fence.matchAsPrefix(line.text, line.pos)?.group(0)
          case final fence?) {
        return leaf(fence, kind: BlockKind.fence);
      }
      if (line.text[line.pos] == '>') {
        open(BlockKind.quote, 0);
        line.moveTo(line.pos + 1 + _space(line, line.pos + 1));
        continue;
      }
      if (_rule.matchAsPrefix(line.text, line.pos) != null) {
        return leaf(null, isOpen: false, kind: BlockKind.rule);
      }
      final kind = [
        for (final kind in [BlockKind.bullets, BlockKind.numbers])
          if (_listSign(line, kind) != null) kind,
      ].firstOrNull;
      if (kind == null) {
        final end = htmlEnd(line.text, line.pos);
        if (end != null) {
          final isOpen = !end.hasMatch(line.text);
          leaf(null, isOpen: isOpen, kind: BlockKind.html);
          if (isOpen) _htmlEnd = end;
          return;
        }
        if (_heading.matchAsPrefix(line.text, line.pos) != null) {
          return leaf(null, isOpen: false, kind: BlockKind.heading);
        }
        return leaf(null);
      }
      if (_open.last.kind != kind) open(kind, _listSign(line, kind)!);
      final sign = (kind == BlockKind.bullets ? _bullet : _number)
          .matchAsPrefix(line.text, line.pos)!
          .group(0)!;
      final indent = line.indentAfter(sign.length);
      open(BlockKind.item, indent - line.baseColumn);
      line.moveToColumn(indent);
    }
  }
}
