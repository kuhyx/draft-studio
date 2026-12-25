import 'package:draft_studio_app/src/grafted_text.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/draft_kit.dart';

typedef _Key = LogicalKeyboardKey;
typedef _Shown = (String text, (int, int) selection);
typedef _Press = (
  String name,
  _Shown before,
  Future<void> Function(DraftKit kit) press,
  _Shown after,
);

void main() {
  Future<DraftKit> open(WidgetTester tester, String text) async {
    final kit = DraftKit(tester, text: text);
    await kit.open();
    return kit;
  }

  (int, int) marked(DraftKit kit) {
    final GraftedText(:selection, :toBody) = kit.shown;
    return (toBody(selection.baseOffset), toBody(selection.extentOffset));
  }

  testWidgets('a key moves the line, and undo is one step', (tester) async {
    final kit = await open(tester, 'one\ntwo');
    await kit.select(5);
    await kit.press(_Key.arrowUp, alt: true);
    expect(kit.body, 'two\none');
    expect(marked(kit), (1, 1));
    await kit.press(_Key.keyZ, control: true);
    expect(kit.body, 'one\ntwo');
    await kit.close();
  });

  testWidgets('Enter goes on with a list, Shift+Enter does not', (
    tester,
  ) async {
    final kit = await open(tester, '1. a\n2. b');
    await kit.select(4);
    await kit.write('\n');
    expect(kit.body, '1. a\n2. \n3. b');
    expect(marked(kit), (8, 8));
    await kit.press(_Key.enter, shift: true);
    expect(kit.body, '1. a\n2. \n\n3. b');
    await kit.close();
  });

  testWidgets('Backspace drops the sign of an item', (tester) async {
    final kit = await open(tester, '- a');
    await kit.select(2);
    await kit.press(_Key.backspace);
    expect(kit.body, 'a');
    await kit.close();
  });

  testWidgets('Escape drops the selection, and Ctrl+U gets it back', (
    tester,
  ) async {
    final kit = await open(tester, 'one two');
    await kit.select(0, 3);
    await kit.press(_Key.escape);
    expect(marked(kit), (3, 3));
    await kit.press(_Key.keyU, control: true);
    expect(marked(kit), (0, 3));
    await kit.press(_Key.keyU, alt: true);
    expect(marked(kit), (3, 3));
    await kit.close();
  });

  testWidgets('without an older selection Ctrl+U takes the text back', (
    tester,
  ) async {
    final kit = await open(tester, 'one');
    await kit.select(1);
    await kit.press(_Key.bracketRight, control: true);
    expect(kit.body, '  one');
    await kit.press(_Key.keyU, control: true);
    expect(kit.body, 'one');
    await kit.press(_Key.keyU, alt: true);
    expect(kit.body, '  one');
    await kit.close();
  });

  testWidgets('Alt and arrows go by blocks, with Shift they select', (
    tester,
  ) async {
    final kit = await open(tester, 'one\n\ntwo six');
    await kit.select(7);
    await kit.press(_Key.arrowRight, alt: true, shift: true);
    expect(marked(kit), (7, 12));
    await kit.press(_Key.arrowLeft, alt: true, shift: true);
    expect(marked(kit).$1, 7);
    await kit.press(_Key.arrowLeft, alt: true);
    expect(marked(kit), (0, 0));
    await kit.press(_Key.arrowRight, alt: true);
    expect(marked(kit), (3, 3));
    await kit.press(_Key.arrowDown, alt: true);
    await kit.press(_Key.arrowDown, alt: true, shift: true);
    await kit.press(_Key.arrowUp, alt: true, shift: true);
    expect(kit.body, '\none\none\none\ntwo six');
    await kit.close();
  });

  // The text and the selection before, the keys, and what is there after.
  for (final (name, before, press, after) in <_Press>[
    (
      'Ctrl+Shift+K drops the line',
      ('a\nbcd\nefgh\ni', (4, 4)),
      (kit) => kit.press(_Key.keyK, control: true, shift: true),
      ('a\nefgh\ni', (4, 4)),
    ),
    (
      'Ctrl+Enter opens a line below',
      ('  ab\nc', (3, 3)),
      (kit) => kit.press(_Key.enter, control: true),
      ('  ab\n  \nc', (7, 7)),
    ),
    (
      'Alt+L selects the line',
      ('a\nbc\nd', (3, 3)),
      (kit) => kit.press(_Key.keyL, alt: true),
      ('a\nbc\nd', (2, 5)),
    ),
    (
      'Ctrl+[ takes spaces from the line',
      ('    ab', (5, 5)),
      (kit) => kit.press(_Key.bracketLeft, control: true),
      ('  ab', (3, 3)),
    ),
    (
      'Alt+Shift+A makes the words a comment',
      ('a b c', (2, 3)),
      (kit) => kit.press(_Key.keyA, alt: true, shift: true),
      ('a <!-- b --> c', (7, 8)),
    ),
    (
      r'Ctrl+Shift+\ goes to the other bracket',
      ('(a [b] c)', (0, 0)),
      (kit) => kit.press(_Key.backslash, control: true, shift: true),
      ('(a [b] c)', (9, 9)),
    ),
    (
      'Ctrl+I selects what is around the cursor',
      ('a bc', (3, 3)),
      (kit) => kit.press(_Key.keyI, control: true),
      ('a bc', (0, 4)),
    ),
    (
      'Ctrl+Alt+Down goes to the line below',
      ('one\ntwo', (1, 1)),
      (kit) => kit.press(_Key.arrowDown, control: true, alt: true),
      ('one\ntwo', (5, 5)),
    ),
    (
      'Ctrl+Alt+Up goes to the line above',
      ('one\ntwo', (4, 6)),
      (kit) => kit.press(_Key.arrowUp, control: true, alt: true),
      ('one\ntwo', (2, 2)),
    ),
    (
      'Ctrl+Alt+Up in the first line does nothing',
      ('one\ntwo', (1, 1)),
      (kit) => kit.press(_Key.arrowUp, control: true, alt: true),
      ('one\ntwo', (1, 1)),
    ),
    (
      'a German keyboard has another sign on the place of the backslash',
      ('(a)', (0, 0)),
      (kit) => kit.press(
        _Key.numberSign,
        place: PhysicalKeyboardKey.backslash,
        control: true,
        shift: true,
      ),
      ('(a)', (3, 3)),
    ),
    (
      'a German plus on the place of a bracket is left to the browser',
      ('one', (1, 1)),
      (kit) => kit.press(
        _Key.add,
        place: PhysicalKeyboardKey.bracketRight,
        control: true,
      ),
      ('one', (1, 1)),
    ),
  ]) {
    testWidgets(name, (tester) async {
      final (text, (from, to)) = before;
      final kit = await open(tester, text);
      await kit.select(from, to);
      await press(kit);
      expect((kit.body, marked(kit)), after);
      await kit.close();
    });
  }

  testWidgets('on a Mac it is Cmd, and Alt still moves lines', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final kit = await open(tester, 'one\ntwo');
    await kit.select(5);
    await kit.press(_Key.arrowUp, alt: true);
    await kit.press(_Key.slash, meta: true);
    expect(kit.body, '<!-- two -->\none');
    await kit.close();
    debugDefaultTargetPlatformOverride = null;
  });
}
