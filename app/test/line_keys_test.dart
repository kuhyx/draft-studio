import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/block_keys.dart';
import 'package:draft_studio_app/src/line_keys.dart';
import 'package:draft_studio_app/src/markdown_keys.dart';
import 'package:draft_studio_app/src/selection_steps.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/key_cases.dart';

typedef _Command = KeyEdit? Function(String text, Range selection);

/// Backspace, or the single letter that any text field drops.
KeyEdit _backspace(String text, Range at) {
  final (from, to) = at;
  if (from != to) return (splices: [Splice(from, to, '')], selection: at);
  return backspaceKey(text, to) ??
      (splices: [Splice(to - 1, to, '')], selection: (to - 1, to - 1));
}

final Map<String, _Command> _commands = {
  'Alt-ArrowUp': (text, at) => moveLines(text, at, isDown: false),
  'Alt-ArrowDown': (text, at) => moveLines(text, at, isDown: true),
  'Shift-Alt-ArrowUp': (text, at) => copyLines(text, at, isDown: false),
  'Shift-Alt-ArrowDown': (text, at) => copyLines(text, at, isDown: true),
  'Shift-Mod-k': deleteLines,
  'Mod-Enter': openLine,
  'Shift-Enter': breakLine,
  'Enter': enterKey,
  'Backspace': _backspace,
  'Alt-l': selectLines,
  'Mod-]': indentLines,
  'Mod-[': unindentLines,
  'Mod-/': commentLines,
  'Alt-A': commentWords,
  'Escape': dropSelection,
  r'Shift-Mod-\': jumpToBracket,
  'Mod-i': selectAround,
  'Alt-ArrowLeft': (text, at) => moveByBlock(text, at, isForward: false),
  'Alt-ArrowRight': (text, at) => moveByBlock(text, at, isForward: true),
  'Shift-Alt-ArrowLeft': (text, at) =>
      moveByBlock(text, at, isForward: false, isSelecting: true),
  'Shift-Alt-ArrowRight': (text, at) =>
      moveByBlock(text, at, isForward: true, isSelecting: true),
};

(String, Range) _read(String marked) {
  final text = marked.replaceAll(RegExp(r'[|^]'), '');
  final head = marked.indexOf('|');
  final base = marked.indexOf('^');
  if (base < 0) return (text, (head, head));
  return (text, base < head ? (base, head - 1) : (base - 1, head));
}

void _check(KeyCases cases) {
  for (final MapEntry(key: name, value: all) in cases.entries) {
    test('$name does what the old editor did', () {
      for (final (before, after) in all) {
        final (text, selection) = _read(before);
        final edit = _commands[name]!(text, selection);
        final got = edit == null
            ? null
            : (applySplices(text, edit.splices), edit.selection);
        expect(
          got,
          after == null ? null : _read(after),
          reason: '$name in "$before"',
        );
      }
    });
  }
}

void main() {
  group('lines:', () => _check(lineCases));
  group('markup:', () => _check(markupCases));
  group('blocks:', () => _check(blockCases));

  test('selections come back one by one, and go forward again', () {
    final start = DateTime(2026);
    DateTime after(int ms) => start.add(Duration(milliseconds: ms));
    final steps = SelectionSteps()
      ..moved((0, 0), start)
      ..moved((1, 1), after(100))
      ..moved((2, 2), after(900))
      ..moved((2, 5), after(1000));
    expect(steps.back((7, 7)), (2, 5));
    expect(steps.back((2, 5)), (2, 2));
    expect(steps.forward((2, 2)), (2, 5));
    expect(steps.back((2, 5)), (2, 2));
    expect(steps.back((2, 2)), (0, 0));
    expect(steps.back((0, 0)), null);
    steps.clear();
    expect(steps.forward((0, 0)), null);
  });
}
