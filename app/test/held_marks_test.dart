import 'dart:async';

import 'package:design_system/testing.dart';
import 'package:draft_studio_app/src/held_cards.dart';
import 'package:draft_studio_app/src/held_marks.dart';
import 'package:draft_studio_app/src/history_sheet.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/held_kit.dart';
import 'support/held_server.dart';

void main() {
  testWidgets('marks: a colour each, lit under the pointer, gone when edited', (
    tester,
  ) async {
    final fake = HeldServer([
      answer(from: 4, to: 7),
      answer(
        id: 'h2',
        from: 0,
        to: 3,
        failed: [
          {'key': 'k', 'reason': 'r'},
        ],
      ),
      answer(id: 'h3'),
    ]);
    final editor = await showHeld(tester, fake, size: const Size(700, 900));
    final context = tester.element(find.byType(HeldCards));
    final marks = heldMarks(context, editor);
    expect([for (final t in marks.tints) t.span], [(4, 7), (0, 3)]);
    expect([for (final g in marks.grafts) g.at], [3, 7]);
    final [first, second] = marks.tints;
    expect(first.style.decorationColor, isNot(second.style.decorationColor));
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Row(children: [for (final g in marks.grafts) g.child]),
      ),
    );
    expect(byKey('held-mark-h1'), findsOneWidget);
    expect(byKey('held-mark-h2'), findsOneWidget);
  });

  testWidgets('marks follow the text, and hovering lights them', (
    tester,
  ) async {
    final fake = HeldServer([answer(from: 4, to: 7)]);
    final editor = await showHeld(tester, fake);
    final context = tester.element(find.byType(HeldCards));
    expect(heldMarks(context, editor).tints.single.span, (4, 7));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(byKey('held-h1')));
    await tester.pump();
    expect(editor.litHeld.value, 'h1');
    expect(
      heldMarks(context, editor).tints.single.style.decorationThickness,
      3,
    );
    await mouse.moveTo(Offset.zero);
    await tester.pump();
    expect(editor.litHeld.value, isNull);
    await mouse.removePointer();

    editor.session.type('>> one two three');
    expect(heldMarks(context, editor).tints.single.span, (7, 10));
    editor.session.type('>> one tXo three');
    expect(heldMarks(context, editor).tints, isEmpty);
    await settle(tester);
  });

  testWidgets('history: newest first, restore closes, a failure stays', (
    tester,
  ) async {
    final fake = HeldServer([answer(from: 4, to: 7)])
      ..history = [
        {'ts': 1000, 'type': 'edit', 'v': 1, 'text': 'first\n${'x' * 200}'},
        {'ts': 2000, 'type': 'ask', 'question': 'why?', 'answer': 'so'},
        {'ts': 3000, 'type': 'other'},
        {'ts': 4000, 'type': 'edit', 'v': 2, 'text': 'second'},
      ];
    final editor = await showHeld(tester, fake);
    final context = tester.element(find.byType(HeldCards));
    unawaited(showHistory(context, editor));
    await settle(tester);
    expect(find.text('why? - so'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('second')).dy,
      lessThan(tester.getTopLeft(find.text('why? - so')).dy),
    );
    expect(find.text('first ${'x' * 154}'), findsOneWidget);
    expect(find.byType(Divider), findsNWidgets(2));
    fake.refuse = 'no-version';
    await tapKey(tester, 'restore-1');
    expect(find.byType(Dialog), findsOneWidget);
    await expectWcagAaa(tester);
    fake.refuse = null;
    await tapKey(tester, 'restore-1');
    expect(find.byType(Dialog), findsNothing);
    expect(fake.posts.last, contains('"v":1'));
    expect(editor.session.body.text, 'old words');

    // The audit resizes the page, which builds the cards anew.
    final after = tester.element(find.byType(HeldCards));

    unawaited(showHistory(after, editor));
    await settle(tester);
    await tester.tap(find.bySemanticsIdentifier('close'));
    await settle(tester);
    expect(find.byType(Dialog), findsNothing);

    fake.server.dead = true;
    unawaited(showHistory(after, editor));
    await settle(tester);
    expect(find.byType(Dialog), findsNothing);
  });
}
