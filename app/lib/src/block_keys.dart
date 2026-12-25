import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/line_keys.dart';
import 'package:draft_studio_app/src/markdown_blocks.dart';

final _word = RegExp(r'[^\s,.;:]');
final _sign = RegExp(r'\s*(>|[-+*]|\d+[.)])');

/// A block, with the sign it begins with as a part of its own.
class _Part {
  new(this.from, this.to, [this.around]);

  factory of(Block block, String text, [_Part? around]) {
    final part = _Part(block.from, block.to, around);
    if (block.kind case BlockKind.quote || BlockKind.item) {
      final found = _sign.matchAsPrefix(text, block.from)!;
      final sign = found.group(1)!;
      part.parts.add(_Part(found.end - sign.length, found.end, part));
    }
    for (final child in block.children) {
      part.parts.add(_Part.of(child, text, part));
    }
    return part;
  }

  final int from;
  final int to;
  final _Part? around;
  final List<_Part> parts = [];

  /// The innermost part for which [isIn] holds, as for all around it.
  _Part innermost(bool Function(_Part part) isIn) {
    for (final part in parts) {
      if (isIn(part)) return part.innermost(isIn);
    }
    return this;
  }
}

/// Selects the block around [selection]: the paragraph, then the item, then
/// its list. The whole text is no block.
KeyEdit? selectAround(String text, Range selection) {
  final root = _Part.of(readBlocks(text), text);
  final from = selection.$1 < selection.$2 ? selection.$1 : selection.$2;
  final to = selection.$1 + selection.$2 - from;
  final behind = root.innermost((part) => part.from <= from && from < part.to);
  final before = root.innermost((part) => part.from < from && from <= part.to);
  final isInside =
      from == to && before.from >= behind.from && before.to <= behind.to;
  for (
    var part = isInside ? before : behind;
    part.around != null;
    part = part.around!
  ) {
    if ((part.from < from && part.to >= to) ||
        (part.to > to && part.from <= from)) {
      return (splices: [], selection: (part.from, part.to));
    }
  }
  return null;
}

/// Moves the cursor to the end of the block that comes next, or to the start
/// of the one before; with [isSelecting] it takes the words along.
KeyEdit moveByBlock(
  String text,
  Range selection, {
  required bool isForward,
  bool isSelecting = false,
}) {
  final head = selection.$2;
  var part = _Part.of(
    readBlocks(text),
    text,
  ).innermost((part) => part.from < head && head < part.to);
  for (var at = head; ;) {
    final next = isForward
        ? part.parts.where((one) => one.to > at).firstOrNull
        : part.parts.where((one) => one.from < at).lastOrNull;
    if (next == null) break;
    if (next.parts.isNotEmpty ||
        next.to - next.from > 2 ||
        text.substring(next.from, next.to).contains(_word)) {
      part = next;
    } else {
      at = isForward ? next.to : next.from;
    }
  }
  final to = isForward ? part.to : part.from;
  return (splices: [], selection: (isSelecting ? selection.$1 : to, to));
}
