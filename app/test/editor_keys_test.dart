import 'package:draft_studio_app/src/grafted_text.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/draft_kit.dart';

typedef _Key = LogicalKeyboardKey;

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
