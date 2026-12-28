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
    List<TextGraft> grafts, {
    Widget? floating,
    int? anchor,
  }) async {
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
              floating: floating,
              anchor: anchor,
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

  testWidgets('the floating box keeps off the buttons in its line', (
    tester,
  ) async {
    const box = SizedBox(key: Key('box'), width: 90, height: 30);
    Future<(Rect, Rect)> placed(String body, int at) async {
      await show(
        tester,
        body,
        [TextGraft(at + 3, button('yes', () {}, height: 60))],
        floating: box,
        anchor: at,
      );
      return (
        tester.getRect(find.byKey(const Key('box'))),
        tester.getRect(find.byType(TextButton)),
      );
    }

    // No room above the first line: under it, and under its button.
    final (under, first) = await placed('one two three', 0);
    expect(under.top, greaterThanOrEqualTo(first.bottom));
    final (over, low) = await placed('one\n\n\n\n\ntwo three', 8);
    expect(over.bottom, lessThanOrEqualTo(low.top));
    expect(over.top, greaterThanOrEqualTo(0));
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

  testWidgets('a picture that comes before a button takes its own line', (
    tester,
  ) async {
    await show(tester, 'one two three', [TextGraft(7, button('yes', () {}))]);
    final line = tester.getRect(find.byType(TextButton));
    await show(tester, 'one\n two three', [
      TextGraft(3, button('picture', () {}, height: 100), isBlock: true),
      TextGraft(8, button('yes', () {})),
    ]);
    final field = tester.getRect(find.byType(TextField));
    final [picture, yes] = [
      for (final one in find.byType(TextButton).evaluate())
        tester.getRect(find.byWidget(one.widget)),
    ];
    // Alone between its two lines: at the edge, and all words under it.
    expect(picture.left, closeTo(field.left, 1));
    expect(picture.height, greaterThanOrEqualTo(100));
    expect(yes.top, greaterThanOrEqualTo(picture.bottom));
    expect(yes.size, line.size);
  });

  testWidgets('a word in the making keeps its underline beside a graft', (
    tester,
  ) async {
    final grafts = [TextGraft(7, button('yes', () {}))];
    await show(tester, 'one two three', grafts);
    await tester.showKeyboard(find.byType(TextField));
    text.moveTo(7);
    await tester.pump();
    String underlined() {
      final out = StringBuffer();
      tester
          .renderObject<RenderGraftLayout>(find.byType(GraftLayout))
          .letters!
          .text!
          .visitChildren((span) {
            if (span case TextSpan(
              :final text?,
              style: TextStyle(decoration: TextDecoration.underline),
            )) {
              out.write(text);
            }
            return true;
          });
      return out.toString();
    }

    void compose(String word, {required bool isDone}) =>
        tester.testTextInput.updateEditingValue(
          TextEditingValue(
            text: 'one two$graftLetter$word three',
            selection: TextSelection.collapsed(offset: 8 + word.length),
            composing: isDone
                ? TextRange.empty
                : TextRange(start: 8, end: 8 + word.length),
          ),
        );
    compose('ni', isDone: false);
    await tester.pump();
    expect(heard, ['one twoni three']);
    expect(underlined(), 'ni');
    // The page builds again, as after each answer of the server.
    await show(tester, 'one twoni three', grafts);
    expect(text.value.composing, const TextRange(start: 8, end: 10));
    expect(underlined(), 'ni');
    compose('\u306B', isDone: true);
    await tester.pump();
    expect(heard.last, 'one two\u306B three');
    expect(text.caret, 8);
    expect(underlined(), isEmpty);
  });
}
