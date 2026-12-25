import 'dart:math' as math;

import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/markdown_blocks.dart';

/// What a key does to a text: the changes, counted in the text before them,
/// and the selection after them, from its fixed to its moving end.
typedef KeyEdit = ({List<Splice> splices, Range selection});

/// The sign of one list item or quotation around a place, as columns of the
/// line it starts on.
class _Sign {
  new(this.block, this.from, this.to, this.before, this.sign, this.after);

  /// The quotation, or the item.
  final Block block;
  final int from;
  final int to;

  /// The spaces before and behind the sign.
  final String before;
  final String sign;
  final String after;

  bool get isItem => block.kind == BlockKind.item;
  bool get isNumber => isItem && block.parent!.kind == BlockKind.numbers;

  /// Spaces as wide as the sign; the quotation keeps its sign.
  String blank(int? width, {bool trailing = true}) {
    final out = isItem ? before : '$before>';
    if (width != null) return out.padRight(width);
    final gap = math.max(0, to - from - out.length - after.length);
    return '$out${' ' * gap}${trailing ? after : ''}';
  }

  /// The sign of the item [add] places further.
  String next(String text, int add) {
    final number = isNumber ? '${_numberOf(block, text).$2 + add}' : '';
    return '$before$number$sign$after';
  }
}

final _quoteSign = RegExp(' *>( ?)');
final _numberSign = RegExp(r'( *)\d+([.)])( *)');
final _bulletSign = RegExp(r'( *)([-+*])( {1,4}\[[ xX]\])?( +)');
final _itemNumber = RegExp(r'(\s*)(\d+)(?=[.)])');
final _signsOnly = RegExp(r'^[\s>]*$');
final _word = RegExp(r'\S');

/// Where the number of [item] stands, and the number.
(Range, int) _numberOf(Block item, String text) {
  final found = _itemNumber.matchAsPrefix(text, item.from)!;
  final from = item.from + found.group(1)!.length;
  return ((from, found.end), int.parse(found.group(2)!));
}

int _lineStart(String text, int at) =>
    at == 0 ? 0 : text.lastIndexOf('\n', at - 1) + 1;

int _lineEnd(String text, int at) => switch (text.indexOf('\n', at)) {
  -1 => text.length,
  final end => end,
};

/// The signs around [block], from the outside in; none inside of code.
List<_Sign> _signs(Block block, String text) {
  if (block.chain.any((one) => one.kind == BlockKind.fence)) return [];
  final out = <_Sign>[];
  for (final one in block.chain.toList().reversed) {
    final start = one.from - _lineStart(text, one.from);
    final line = text.substring(one.from, _lineEnd(text, one.from));
    void add(int length, String before, String sign, String after) {
      final extra = after.length >= ('.)'.contains(sign) ? 4 : 5) ? 4 : 0;
      out.add(
        _Sign(
          one,
          start,
          start + length - extra,
          before,
          sign,
          after.substring(extra),
        ),
      );
    }

    if (one.kind == BlockKind.quote) {
      final found = _quoteSign.matchAsPrefix(line)!;
      add(found.end, '', '>', found.group(1)!);
    } else if (one.kind != BlockKind.item) {
      continue;
    } else if (one.parent!.kind == BlockKind.numbers) {
      final found = _numberSign.matchAsPrefix(line);
      if (found == null) continue;
      add(found.end, found.group(1)!, found.group(2)!, found.group(3)!);
    } else if (_bulletSign.matchAsPrefix(line) case final found?) {
      // A new task is an open one.
      final task = found.group(3)?.replaceAll(RegExp('[xX]'), ' ') ?? '';
      add(
        found.end,
        found.group(1)!,
        '${found.group(2)}$task',
        found.group(4)!,
      );
    }
  }
  return out;
}

/// The items behind [item] get the numbers that follow, as long as they
/// were in order.
List<Splice> _renumber(Block item, String text, [int offset = 0]) {
  final items = item.parent!.children;
  final out = <Splice>[];
  int? last;
  for (final one in items.skip(items.indexOf(item))) {
    final (span, number) = _numberOf(one, text);
    if (last != null) {
      if (number != last + 1) break;
      out.add(Splice(span.$1, span.$2, '${last + 2 + offset}'));
    }
    last = number;
  }
  return out;
}

/// Enter at [pos] behind a list item or in a quotation: the next line gets
/// the signs too, and an item without words ends its list. Null elsewhere.
KeyEdit? continueMarkup(String text, int pos) {
  final start = _lineStart(text, pos);
  final line = text.substring(start, _lineEnd(text, pos));
  final column = pos - start;
  final signs = _signs(readBlocks(text).at(pos), text);
  while (signs.isNotEmpty && signs.last.from > column) {
    signs.removeLast();
  }
  if (signs.isEmpty) return null;
  final inner = signs.last;
  final signEnd = inner.to - inner.after.length;
  if (signEnd > column) return null;
  final outer = signs.length > 1 ? signs[signs.length - 2] : null;
  final isEmpty = !line
      .substring(math.min(inner.to, line.length))
      .contains(_word);
  final above = start == 0
      ? ''
      : text.substring(_lineStart(text, start - 1), start - 1);
  if (inner.isItem && isEmpty) {
    if (inner.block.from < start &&
        !_signsOnly.hasMatch(
          line.substring(0, math.min(inner.to, line.length)),
        )) {
      return null;
    }
    final items = inner.block.parent!.children;
    if (items.first.to >= pos ||
        (items.length > 1 && items[1].to < pos) ||
        (start > 0 && !above.contains(RegExp(r'[^\s>]')))) {
      final isNested = outer != null && outer.isItem;
      final from = start + (isNested ? outer.from : outer?.to ?? 0);
      final insert = isNested ? outer.next(text, 1) : '';
      return (
        splices: [
          Splice(from, pos, insert),
          if (inner.isNumber) ..._renumber(inner.block, text, -2),
          if (isNested && outer.isNumber) ..._renumber(outer.block, text),
        ],
        selection: (from + insert.length, from + insert.length),
      );
    }
    // The second of two items: a blank line between them, and he goes on.
    final insert = '${_blankLine(signs, line)}\n';
    return (
      splices: [Splice(start, start, insert)],
      selection: (pos + insert.length, pos + insert.length),
    );
  }
  if (!inner.isItem && isEmpty && start > 0) {
    final quoted = RegExp(r'>\s*$').firstMatch(above);
    if (quoted != null && quoted.start == inner.from) {
      // The second empty line of a quotation ends it.
      final from = start - 1 - above.length + quoted.start;
      final at = start + inner.from - (start - 1 - from);
      return (
        splices: [
          Splice(from, start - 1, ''),
          Splice(start + inner.from, start + line.length, ''),
        ],
        selection: (at, at),
      );
    }
  }
  final isContinued = inner.isItem && inner.block.from < start;
  final insert = StringBuffer();
  if (!isContinued ||
      RegExp(r'^[\s\d.)\-+*>]*').firstMatch(line)!.end >= inner.to) {
    for (final (index, sign) in signs.indexed) {
      insert.write(
        sign != inner
            ? sign.blank(
                columnsOf(line, math.min(signs[index + 1].from, line.length)) -
                    insert.length,
              )
            : isContinued
            ? sign.blank(null)
            : sign.next(text, 1),
      );
    }
  }
  final from = start + line.substring(0, column).trimRight().length;
  final next =
      '${_isLoose(inner, text) ? '${_blankLine(signs, line)}\n' : ''}'
      '$insert';
  final at = from + 1 + next.length;
  return (
    splices: [
      Splice(from, pos, '\n$next'),
      if (inner.isNumber) ..._renumber(inner.block, text),
    ],
    selection: (at, at),
  );
}

/// Whether blank lines part the items of the list.
bool _isLoose(_Sign sign, String text) {
  if (!sign.isItem) return false;
  final items = sign.block.parent!.children;
  if (items.length < 2) return false;
  final end = _lineEnd(text, items.first.to);
  final last = text.substring(_lineStart(text, items.first.to), end);
  final next = _signsOnly.hasMatch(last) ? end : end + 1;
  return next < _lineStart(text, items[1].from);
}

String _blankLine(List<_Sign> signs, String line) {
  final out = StringBuffer();
  final last = signs.length - 2;
  for (var i = 0; i <= last; i++) {
    out.write(
      signs[i].blank(
        i < last
            ? columnsOf(line, math.min(signs[i + 1].from, line.length)) -
                  out.length
            : null,
        trailing: i < last,
      ),
    );
  }
  return out.toString();
}
