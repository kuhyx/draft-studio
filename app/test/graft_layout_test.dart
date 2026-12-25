import 'dart:ui' show SemanticsFlag;

import 'package:draft_studio_app/src/graft_layout.dart';
import 'package:draft_studio_app/src/grafted_text.dart';
import 'package:draft_studio_app/src/text_marks.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final heard = <String>[];
  late GraftedText text;
  final scroll = ScrollController();
  final focus = FocusNode();

  Future<void> show(
    WidgetTester tester,
    String body,
    List<TextGraft> grafts,
  ) async {
    text.show(body, const [], grafts);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            controller: scroll,
            child: GraftLayout(
              rooms: text.rooms,
              scroll: scroll,
              field: Semantics(
                label: 'words',
                child: TextField(
                  controller: text,
                  focusNode: focus,
                  maxLines: null,
                  decoration: null,
                  strutStyle: StrutStyle.disabled,
                ),
              ),
              grafts: [for (final graft in grafts) graft.child],
            ),
          ),
        ),
      ),
    );
  }

  setUp(() {
    heard.clear();
    text = GraftedText('one two three', heard.add);
  });

  Widget button(String label, VoidCallback onTap, {double height = 40}) =>
      Semantics(
        container: true,
        button: true,
        label: label,
        onTap: onTap,
        child: TextButton(
          onPressed: onTap,
          child: SizedBox(width: 60, height: height),
        ),
      );

  testWidgets('a graft lies in the text, and no offset shifts', (tester) async {
    final semantics = tester.ensureSemantics();
    var taps = 0;
    await show(tester, 'one two three', [
      TextGraft(7, button('yes', () => taps++)),
    ]);
    final layout = tester.renderObject<RenderGraftLayout>(
      find.byType(GraftLayout),
    );
    double x(int at) {
      final letters = layout.letters!;
      return letters
          .localToGlobal(
            letters.getLocalRectForCaret(TextPosition(offset: at)).topLeft,
          )
          .dx;
    }

    final box = tester.getRect(find.byType(TextButton));
    expect(box.left, closeTo(x(7), 2));
    expect(box.right, closeTo(x(text.toField(8) - 1), 2));
    await tester.tap(find.byType(TextButton));
    expect(taps, 1);
    expect(focus.hasFocus, isFalse);
    // The button is a node of its own beside the one text field.
    final field = find.semantics.byFlag(SemanticsFlag.isTextField);
    expect(field, findsOne);
    expect(field.evaluate().single.label, 'words');
    expect(field.evaluate().single.childrenCount, 0);
    expect(find.semantics.byLabel('yes'), findsOne);
    semantics.dispose();
  });

  testWidgets('typing and deleting at a graft changes only the draft', (
    tester,
  ) async {
    await show(tester, 'one two three', [
      TextGraft(7, button('yes', () {})),
      TextGraft(13, button('picture', () {}, height: 100), isBlock: true),
    ]);
    await tester.showKeyboard(find.byType(TextField));
    text.moveTo(7);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    expect(heard, ['one tw three']);
    expect(text.caret, 6);
    text.moveTo(12);
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    expect(text.body, 'one tw three');
    expect(text.caret, 12);
    text.moveTo(6);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    expect(text.caret, 5);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    expect(text.caret, 6);
  });

  testWidgets('a graft that grows moves the text in the same frame', (
    tester,
  ) async {
    await show(tester, 'one\ntwo', [
      TextGraft(3, button('p', () {}, height: 50), isBlock: true),
    ]);
    final small = tester.getSize(find.byType(TextField)).height;
    await show(tester, 'one\ntwo', [
      TextGraft(3, button('p', () {}, height: 150), isBlock: true),
    ]);
    expect(tester.getSize(find.byType(TextField)).height, small + 100);
  });
}
