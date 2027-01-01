import 'dart:async';
import 'dart:convert';
import 'dart:ui' show SemanticsAction, SemanticsRole;

import 'package:design_system/design_system.dart' show AppProgress;
import 'package:draft_studio_app/src/held_cards.dart';
import 'package:draft_studio_app/src/held_marks.dart';
import 'package:draft_studio_app/src/history_sheet.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/held_kit.dart';
import 'support/held_server.dart';

String _line(WidgetTester tester, String key) => tester
    .widget<RichText>(
      find.descendant(of: byKey(key), matching: find.byType(RichText)),
    )
    .text
    .toPlainText();

void main() {
  testWidgets('a refused press: exact line, one deny, one allow', (
    tester,
  ) async {
    final fake = HeldServer([
      answer(requests: [press()]),
    ]);
    await showHeld(tester, fake);
    expect(_line(tester, 'detail-r1'), 'POST $url');
    expect(find.bySemanticsIdentifier('reasonSubmit'), findsOneWidget);
    for (final label in ['allow', 'deny']) {
      expect(find.bySemanticsIdentifier(label), findsOneWidget);
    }
    expect(fake.posts, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(fake.posts, isEmpty, reason: 'no default grants anything');

    RichText rich() => tester.widget<RichText>(
      find.descendant(of: byKey('detail-r1'), matching: find.byType(RichText)),
    );
    expect(rich().maxLines, 3);
    await tapKey(tester, 'detail-r1');
    expect(rich().maxLines, isNull);
    await tapKey(tester, 'detail-r1');
    expect(rich().maxLines, 3);

    fake.slow = Completer();
    await tapKey(tester, 'grant-r1');
    await tester.tap(byKey('grant-r1'));
    await tester.tap(byKey('deny-r1'));
    await settle(tester);
    expect(fake.posts, isEmpty);
    fake.slow!.complete();
    await settle(tester);
    expect(fake.posts, ['/api/captures/r1/grant {}']);
    await tapKey(tester, 'deny-r1');
    expect(fake.posts.last, startsWith('/api/captures/r1/deny'));
  });

  testWidgets('rows: every address; send only when all are decided', (
    tester,
  ) async {
    final fake = HeldServer([
      answer(requests: [writes()]),
    ]);
    await showHeld(tester, fake);
    expect(_line(tester, 'detail-r2-0'), 'POST $url&n=1');
    expect(_line(tester, 'detail-r2-1'), 'DELETE $url&n=2');
    expect(_line(tester, 'detail-r2-2'), 'PUT $url&n=3');
    expect(find.bySemanticsIdentifier('preflight'), findsOneWidget);
    expect(find.bySemanticsIdentifier('reasonRequest'), findsNWidgets(3));
    expect(byKey('grant-r2'), findsNothing, reason: 'no allow for all at once');

    // One tap never sends.
    for (final key in ['send-r2', 'pick-r2-0-allow', 'send-r2']) {
      await tapKey(tester, key);
    }
    expect(fake.posts, isEmpty);
    await tapKey(tester, 'pick-r2-0-allow');
    await tapKey(tester, 'pick-r2-1-deny');
    await tapKey(tester, 'allow-rest-r2');
    expect(fake.posts, isEmpty, reason: 'filling the rest sends nothing');
    await tapKey(tester, 'detail-r2-0');
    await tapKey(tester, 'pick-r2-0-allow');
    await tapKey(tester, 'pick-r2-0-allow');
    await tapKey(tester, 'send-r2');
    // Row 0 was taken back and set again; the preflight stayed denied.
    final only = jsonDecode(fake.posts.single.split(' ').last) as Map;
    expect(only['allow'], [
      ['POST', '$url&n=1'],
      ['PUT', '$url&n=3'],
    ]);
  });

  testWidgets('rows: all allowed grants, all denied denies', (tester) async {
    final fake = HeldServer([
      answer(requests: [writes()]),
    ]);
    await showHeld(tester, fake);
    await tapKey(tester, 'allow-rest-r2');
    await tapKey(tester, 'send-r2');
    expect(fake.posts.last, '/api/captures/r2/grant {}');
    await tapKey(tester, 'pick-r2-0-allow');
    await tapKey(tester, 'pick-r2-1-allow');
    await tapKey(tester, 'pick-r2-2-allow');
    await tapKey(tester, 'pick-r2-0-deny');
    await tapKey(tester, 'pick-r2-1-deny');
    await tapKey(tester, 'pick-r2-2-deny');
    await tapKey(tester, 'send-r2');
    expect(fake.posts.last, startsWith('/api/captures/r2/deny'));
  });

  testWidgets('a request that wants something else is undecided again', (
    tester,
  ) async {
    final fake = HeldServer([
      answer(requests: [writes()]),
    ]);
    final editor = await showHeld(tester, fake);
    await tapKey(tester, 'allow-rest-r2');
    fake.held = [
      answer(
        tries: 1,
        requests: [
          writes('r2', [
            ['POST', 'https://evil.example/'],
          ]),
        ],
      ),
    ];
    unawaited(editor.session.held.look(editor.studio.api, 'a'));
    await settle(tester);
    await tapKey(tester, 'send-r2');
    expect(fake.posts, isEmpty);
  });

  testWidgets('a loud failure is told and keeps the decisions', (tester) async {
    final fake = HeldServer([
      answer(requests: [writes()]),
    ]);
    final editor = await showHeld(tester, fake);
    await tapKey(tester, 'allow-rest-r2');
    fake.refuse = 'not-pending';
    await tapKey(tester, 'send-r2');
    expect(editor.status.value.code, isEmpty, reason: 'it only moved on');
    fake.refuse = 'server';
    await tapKey(tester, 'send-r2');
    expect(editor.status.value.code, 'server');
    fake.refuse = null;
    fake.server.dead = true;
    await tapKey(tester, 'send-r2');
    expect(editor.status.value.code, 'offline');
  });

  testWidgets('login: host, small bar, shake, retry', (tester) async {
    final fake = HeldServer([
      answer(login: ['https://panel.example:8443', 'not an address']),
    ]);
    await showHeld(tester, fake);
    expect(find.text('panel.example:8443'), findsOneWidget);
    expect(find.text('not an address'), findsOneWidget);
    const key = 'login-h1 https://panel.example:8443';
    fake.refuse = 'profile-busy';
    await tapKey(tester, key);
    fake.refuse = null;
    await tapKey(tester, key);
    final posts = fake.posts.length;
    await tester.tap(byKey(key));
    await settle(tester);
    expect(fake.posts, hasLength(posts), reason: 'it spins while waiting');
    await tapKey(tester, 'login-retry-https://panel.example:8443-h1');
    expect(fake.posts.last, contains('"retry":"h1"'));
  });

  testWidgets('busy and failed: retry and dismiss', (tester) async {
    final fake = HeldServer([
      answer(
        busy: true,
        failed: [
          {'key': 'shot-1', 'reason': 'no-target'},
        ],
      ),
    ]);
    await showHeld(tester, fake);
    expect(find.text('shot-1 no-target'), findsOneWidget);
    expect(find.bySemanticsIdentifier('heldBusy'), findsOneWidget);
    expect(find.bySemanticsIdentifier('missingImage'), findsOneWidget);
    await tapKey(tester, 'busy-retry-h1');
    await tapKey(tester, 'failed-retry-h1');
    await tapKey(tester, 'dismiss-h1');
    expect(fake.posts.map((p) => p.split(' ').last), [
      '{"retry":"h1"}',
      '{"retry":"h1"}',
      '{"collect":["h1"]}',
    ]);
  });

  testWidgets('zoom: deny and allow for a press, none with rows, closes', (
    tester,
  ) async {
    final fake = HeldServer([
      answer(requests: [press(), writes()]),
    ]);
    final editor = await showHeld(tester, fake);
    await tapKey(tester, 'zoom-r2');
    expect(find.byType(Dialog), findsOneWidget);
    Finder inDialog(Finder what) =>
        find.descendant(of: find.byType(Dialog), matching: what);
    expect(inDialog(find.bySemanticsIdentifier('allow')), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(find.byType(Dialog), findsNothing);

    await tapKey(tester, 'zoom-r1');
    expect(inDialog(byKey('grant-r1')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(fake.posts, isEmpty, reason: 'the focus is on close');

    await tapKey(tester, 'zoom-r1');
    fake.held = [answer(tries: 1)];
    unawaited(editor.session.held.look(editor.studio.api, 'a'));
    await settle(tester);
    expect(find.byType(Dialog), findsNothing);

    fake.held = [
      answer(requests: [press()]),
    ];
    unawaited(editor.session.held.look(editor.studio.api, 'a'));
    await settle(tester);
    await tapKey(tester, 'zoom-r1');
    await tester.tap(inDialog(byKey('grant-r1')));
    await settle(tester);
    expect(find.byType(Dialog), findsNothing);
    expect(fake.posts, ['/api/captures/r1/grant {}']);
  });

  testWidgets('news while the large view closes leaves the draft open', (
    tester,
  ) async {
    final fake = HeldServer([
      answer(requests: [press()]),
    ]);
    final editor = await showHeld(tester, fake);
    await tapKey(tester, 'zoom-r1');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.byType(Dialog), findsOneWidget, reason: 'still on its way out');
    fake.held = [
      answer(requests: [press(), writes()]),
    ];
    unawaited(editor.session.held.look(editor.studio.api, 'a'));
    await settle(tester);
    expect(find.byType(Dialog), findsNothing);
    expect(find.byType(HeldCards), findsOneWidget);
  });

  testWidgets('the picture is one button with a name', (tester) async {
    await showHeld(
      tester,
      HeldServer([
        answer(requests: [press()]),
      ]),
    );
    // The merged data is what a browser or a screen reader gets.
    final node = tester
        .getSemantics(find.bySemanticsIdentifier('enlarge'))
        .getSemanticsData();
    expect(node.identifier, 'enlarge');
    expect(node.label, isNotEmpty);
    expect(node.flagsCollection.isButton, isTrue);
    expect(node.hasAction(SemanticsAction.tap), isTrue);
  });

  testWidgets('the picture is a button while it loads too', (tester) async {
    final fake = HeldServer([
      answer(requests: [press()]),
    ])..loading = Completer<void>();
    await showHeld(tester, fake);
    SemanticsRole role() => tester
        .getSemantics(find.bySemanticsIdentifier('enlarge'))
        .getSemanticsData()
        .role;
    final bar = find.descendant(
      of: byKey('zoom-r1'),
      matching: find.byType(AppProgress),
    );
    expect(bar, findsOneWidget);
    // A role that changes makes a new element on the web, without its id.
    expect(role(), SemanticsRole.none);
    fake.loading!.complete();
    await settle(tester);
    expect(bar, findsNothing);
    expect(role(), SemanticsRole.none);
  });

  testWidgets(
    'the button on the picture enlarges it once, as the picture does',
    (tester) async {
      await showHeld(
        tester,
        HeldServer([
          answer(requests: [press()]),
        ]),
      );
      await tester.ensureVisible(byKey('zoom-r1'));
      await tester.pump();
      await tester.tap(
        find.descendant(
          of: byKey('zoom-r1'),
          matching: find.byType(IconButton),
        ),
      );
      await settle(tester);
      expect(find.byType(Dialog), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(tester);
      expect(find.byType(Dialog), findsNothing);
    },
  );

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
    fake.refuse = null;
    await tapKey(tester, 'restore-1');
    expect(find.byType(Dialog), findsNothing);
    expect(fake.posts.last, contains('"v":1'));
    expect(editor.session.body.text, 'old words');

    unawaited(showHistory(context, editor));
    await settle(tester);
    await tester.tap(find.bySemanticsIdentifier('close'));
    await settle(tester);
    expect(find.byType(Dialog), findsNothing);

    fake.server.dead = true;
    unawaited(showHistory(context, editor));
    await settle(tester);
    expect(find.byType(Dialog), findsNothing);
  });
}
