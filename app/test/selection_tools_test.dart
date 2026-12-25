import 'dart:ui' show Tristate;

import 'package:draft_studio_app/src/draft_text.dart';
import 'package:draft_studio_app/src/graft_layout.dart';
import 'package:draft_studio_app/src/selection_tools.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/draft_kit.dart';

void main() {
  final tools = find.byType(SelectionTools);
  final form = find.descendant(of: tools, matching: find.byType(TextField));

  TextEditingController words(WidgetTester tester) =>
      tester.widget<TextField>(form).controller!;

  testWidgets('float above the selection, also inside a change', (
    tester,
  ) async {
    final kit = DraftKit(
      tester,
      text: 'top\n\n\n\none two three',
      proposals: [change(11, 14, 'zwei')],
    );
    await kit.open();
    await kit.select(3);
    expect(tools, findsNothing);
    await kit.select(12, 14);
    expect(tools, findsOneWidget);
    final line = tester.getTopLeft(kit.field).dy;
    expect(tester.getBottomLeft(tools).dy, greaterThan(line));
    expect(
      tester.getBottomLeft(tools).dy,
      lessThan(tester.getBottomLeft(kit.field).dy),
    );
    await kit.select(12);
    expect(tools, findsNothing);
    await kit.close();
  });

  testWidgets('go below the words when these scroll to the top', (
    tester,
  ) async {
    final kit = DraftKit(
      tester,
      text: [for (var i = 100; i < 200; i++) 'line $i'].join('\n'),
    );
    await kit.open();
    // "line" of the eleventh line; each has nine letters with its end.
    await kit.select(90, 94);
    final box = tester.getRect(find.byType(DraftText));
    Rect line() {
      final letters = tester
          .renderObject<RenderGraftLayout>(find.byType(GraftLayout))
          .letters!;
      return MatrixUtils.transformRect(
        letters.getTransformTo(null),
        letters
            .getBoxesForSelection(
              const TextSelection(baseOffset: 90, extentOffset: 94),
            )
            .single
            .toRect(),
      );
    }

    expect(tester.getRect(tools).bottom, lessThan(line().top));
    // The wheel leaves the selection alone.
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: box.center,
        scrollDelta: Offset(0, line().top - box.top - 10),
      ),
    );
    await kit.settle();
    expect(line().top, closeTo(box.top + 10, 1));
    expect(tester.getRect(tools).top, greaterThan(line().bottom));
    expect(tester.getRect(tools).bottom, lessThan(box.bottom));
    await kit.close();
  });

  testWidgets('stay while he is elsewhere, and the words stay marked', (
    tester,
  ) async {
    final kit = DraftKit(tester);
    await kit.open();
    await kit.select(4, 7);
    expect(kit.shown.showsSelection, isTrue);
    kit.editor.textFocus.unfocus();
    await kit.settle();
    expect(tools, findsOneWidget);
    final span = kit.shown.buildTextSpan(
      context: tester.element(kit.field),
      withComposing: false,
    );
    expect(
      [
        for (final part in span.children!.cast<TextSpan>())
          if (part.style?.backgroundColor != null) part.text,
      ],
      ['two'],
    );
    await kit.close();
  });

  testWidgets('a new selection or another text closes the form', (
    tester,
  ) async {
    final kit = DraftKit(tester);
    await kit.open();
    await kit.select(4, 7);
    await kit.tap('ask');
    expect(form, findsOneWidget);
    await tester.enterText(form, 'why');
    await kit.settle();
    // The same selection keeps the open form.
    kit.editor.session.setTo('someone');
    await kit.settle();
    expect(words(tester).text, 'why');
    await kit.select(4, 6);
    expect(form, findsNothing);
    await kit.tap('change');
    expect(words(tester).text, isEmpty);
    kit.editor.session.type('one two four');
    await kit.settle();
    expect(tools, findsOneWidget);
    expect(form, findsNothing);
    await kit.close();
  });

  testWidgets('the form has the focus, as a semantics node of its own', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final kit = DraftKit(tester);
    await kit.open();
    await kit.select(4, 7);
    final ask = find.bySemanticsIdentifier('ask');
    final card = tester.getSemantics(ask).parent;
    for (final button in ['ask', 'change']) {
      await kit.tap(button);
      expect(tester.widget<TextField>(form).focusNode!.hasPrimaryFocus, isTrue);
      final field = tester.getSemantics(form);
      expect(field.flagsCollection.isTextField, isTrue);
      expect(field.flagsCollection.isFocused, Tristate.isTrue);
      expect(field.rect.size, tester.getSize(form));
      // The browser gives the focus back to a pressed button that moves to
      // another parent, so the card must stay what it was.
      expect(field.childrenCount, 0);
      expect(tester.getSemantics(ask).parent, card);
      expect(card!.flagsCollection.isTextField, isFalse);
    }
    await kit.close();
    semantics.dispose();
  });

  testWidgets('ask: Enter breaks the line, nothing sends without words', (
    tester,
  ) async {
    final kit = DraftKit(tester);
    await kit.open();
    await kit.select(4, 7);
    await kit.tap('ask');
    await tester.enterText(form, ' \n');
    await kit.tap('submit');
    expect(kit.asked, isEmpty);
    expect(form, findsOneWidget);
    expect(tester.widget<TextField>(form).minLines, 2);
    await tester.enterText(form, 'why');
    await tester.testTextInput.receiveAction(TextInputAction.newline);
    await kit.settle();
    expect(kit.asked, isEmpty);
    await tester.enterText(form, 'why\nso? ');
    await kit.tap('submit');
    final (name, request) = kit.asked.single;
    expect(name, 'ask');
    expect(request, {
      'text': 'one two three',
      'from': 4,
      'to': 7,
      'question': 'why\nso?',
    });
    expect(form, findsNothing);
    await kit.close();
  });

  testWidgets('rewrite asks at once, without words', (tester) async {
    final kit = DraftKit(tester);
    await kit.open();
    await kit.select(4, 7);
    await kit.tap('rewrite');
    final (name, request) = kit.asked.single;
    expect(name, 'propose');
    expect(request, containsPair('instruction', ''));
    expect((request['from'], request['to']), (4, 7));
    await kit.close();
  });

  for (final (name, from, to, revised) in [
    ('on an open change revises that change', 5, 6, true),
    ('elsewhere leaves the open change alone', 8, 13, false),
  ]) {
    testWidgets('a comment $name', (tester) async {
      final kit = DraftKit(tester, proposals: [change(4, 7, 'zwei')]);
      await kit.open();
      await kit.select(from, to);
      await kit.tap('change');
      await tester.enterText(form, 'in German');
      await kit.tap('submit');
      final (_, request) = kit.asked.single;
      expect(request['instruction'], 'in German');
      expect(request['revises'], revised ? [1] : isEmpty);
      expect(request['previous'], revised ? 'zwei' : isEmpty);
      expect((request['from'], request['to']), revised ? (4, 7) : (from, to));
      expect(kit.editor.session.proposals, hasLength(1));
      await kit.close();
    });
  }

  testWidgets('undo in the form is for the form alone', (tester) async {
    final kit = DraftKit(tester);
    await kit.open();
    await kit.select(0);
    kit.editor.session.type('zero two three');
    await kit.settle();
    await kit.select(5, 8);
    await kit.tap('ask');
    await tester.enterText(form, 'why');
    await tester.pump(const Duration(seconds: 1));
    await tester.enterText(form, 'why not');
    await tester.pump(const Duration(seconds: 1));
    await kit.press(LogicalKeyboardKey.keyZ, control: true);
    expect(words(tester).text, 'why');
    await kit.press(LogicalKeyboardKey.keyZ, control: true, shift: true);
    expect(words(tester).text, 'why not');
    expect(kit.body, 'zero two three');
    await kit.close();
  });

  testWidgets('the form is at most 70% of a small window', (tester) async {
    final kit = DraftKit(tester);
    await kit.open(size: const Size(400, 800));
    await kit.select(4, 7);
    await kit.tap('ask');
    expect(tester.getSize(form).width, 280);
    await kit.close();
  });
}
