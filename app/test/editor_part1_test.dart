import 'dart:async';
import 'dart:ui';

import 'package:draft_studio_app/src/editor_scope.dart';
import 'package:draft_studio_app/src/editor_tools.dart';
import 'package:draft_studio_app/src/editor_tools_actions.dart';
import 'package:draft_studio_app/src/icons.dart';
import 'package:draft_studio_app/src/intake_form.dart';
import 'package:draft_studio_app/src/studio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'editor_part1_kit.dart';

Finder field(String label) => find.descendant(
  of: button(label),
  matching: find.byType(TextField),
  matchRoot: true,
);

String textOf(WidgetTester tester, int index) => tester
    .widgetList<TextField>(find.byType(TextField))
    .elementAt(index)
    .controller!
    .text;

void main() {
  testWidgets('bar: back, kind, mail buttons, export off until approved', (
    tester,
  ) async {
    final draft = OneDraft();
    await show(tester, draft);
    for (final label in [
      'back',
      'kindMail',
      'lang',
      'undo',
      'redo',
      'history',
      'approve',
      'exportPdf',
      'copyWhatsapp',
      'gmail',
      'to',
      'subject',
    ]) {
      expect(button(label), findsOne, reason: label);
    }
    final off = tester
        .getSemantics(button('exportPdf'))
        .getSemanticsData()
        .flagsCollection;
    expect(off.isEnabled, Tristate.isFalse);
    await press(tester, 'history');
    await press(tester, 'undo');
    await press(tester, 'redo');
    await press(tester, 'back');
    await leave(tester);
  });

  testWidgets('approve, pdf download, and taking it back', (tester) async {
    final draft = OneDraft();
    final browser = await show(tester, draft);
    await press(tester, 'approve');
    expect(draft.posted['/api/drafts/a/approve'], {'text': '**hi**'});
    final on = tester
        .getSemantics(button('approve'))
        .getSemanticsData()
        .flagsCollection;
    expect(on.isToggled, Tristate.isTrue);
    await press(tester, 'exportPdf');
    expect(browser.downloads.single.name, 'Hello.pdf');
    expect(browser.marks, containsPair('pdf', 'Hello.pdf'));
    await press(tester, 'approve');
    expect(draft.posted, contains('/api/drafts/a/unapprove'));
    await leave(tester);
  });

  testWidgets('whatsapp copies the saved text and shows a tick for a moment', (
    tester,
  ) async {
    final copied = <String>[];
    var refuse = false;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method != 'Clipboard.setData') return null;
        if (refuse) throw PlatformException(code: 'no');
        copied.add((call.arguments as Map)['text'] as String);
        return null;
      },
    );
    final draft = OneDraft()..approved = true;
    final browser = await show(tester, draft);
    Finder glyph(String name) => find.descendant(
      of: button('copyWhatsapp'),
      matching: find.byWidgetPredicate((w) => w is LineIcon && w.name == name),
      matchRoot: true,
    );
    expect(glyph('whatsapp'), findsOne);
    await press(tester, 'copyWhatsapp');
    await press(tester, 'copyWhatsapp');
    expect(copied, ['*hi*', '*hi*']);
    expect(glyph('check'), findsOne);
    await tester.pump(EditorTools.flashFor);
    expect(glyph('whatsapp'), findsOne);
    refuse = true;
    await press(tester, 'copyWhatsapp');
    expect(browser.marks, containsPair('status', 'error'));
    // Approval gone on the server: nothing is copied.
    draft.approved = false;
    refuse = false;
    await press(tester, 'copyWhatsapp');
    expect(copied, hasLength(2));
    await leave(tester);
  });

  testWidgets('gmail saves the draft and marks its id', (tester) async {
    final draft = OneDraft();
    final browser = await show(tester, draft);
    await press(tester, 'gmail');
    expect(browser.marks, containsPair('gmail', 'g1'));
    expect(browser.marks, containsPair('status', 'done'));
    await leave(tester);
  });

  testWidgets('a text draft has no mail fields and no gmail', (tester) async {
    await show(tester, OneDraft(kind: 'text'));
    expect(button('kindText'), findsOne);
    expect(button('gmail'), findsNothing);
    expect(button('to'), findsNothing);
    await leave(tester);
  });

  testWidgets('to, subject and lang are saved as yours', (tester) async {
    final draft = OneDraft();
    await show(tester, draft, size: const Size(700, 900));
    await tester.enterText(field('to'), 'a@b.c');
    await tester.enterText(field('subject'), 'Mine ');
    await tester.enterText(field('lang'), 'pl ');
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    final patch = draft.posted['/api/drafts/a/save']! as Map<String, Object?>;
    expect(patch['subjectAuthor'], 'you');
    expect(draft.to, 'a@b.c');
    expect(draft.subject, 'Mine ');
    expect(draft.lang, 'pl');
    await leave(tester);
  });

  testWidgets('the brief goes out once it has words', (tester) async {
    final draft = OneDraft(phase: 'brief');
    await show(tester, draft);
    expect(button('approve'), findsNothing);
    await press(tester, 'sendBrief');
    expect(draft.posted, isEmpty);
    await tester.enterText(field('brief'), '  a letter  ');
    await press(tester, 'sendBrief');
    expect(draft.posted['/api/drafts/a/brief'], {'brief': 'a letter'});
    await leave(tester);
  });

  testWidgets('answers go in order; a new round starts empty and focused', (
    tester,
  ) async {
    final draft = OneDraft(phase: 'intake', kind: 'text')
      ..intake = [
        {'q': 'Old?', 'a': 'yes', 'round': 1},
        {'q': 'For whom?', 'a': null, 'round': 2},
        {'q': 'למי?', 'a': null, 'round': 2},
      ];
    await show(tester, draft);
    expect(find.text('Old?'), findsNothing);
    expect(
      tester.widget<TextField>(field('answer-0')).focusNode!.hasFocus,
      isTrue,
    );
    await tester.enterText(field('answer-0'), 'mum');
    await tester.enterText(field('answer-1'), 'אמא');
    await tester.pump();
    expect(
      tester.widget<TextField>(field('answer-1')).textDirection,
      TextDirection.rtl,
    );
    draft.intake = [
      {'q': 'When?', 'a': null, 'round': 3},
    ];
    await press(tester, 'sendAnswers');
    expect(draft.posted['/api/drafts/a/intake'], {
      'answers': ['mum', 'אמא'],
    });
    await settle(tester);
    expect(textOf(tester, 1), '');
    expect(
      tester.widget<TextField>(field('answer-0')).focusNode!.hasFocus,
      isTrue,
    );
    await leave(tester);
  });

  testWidgets('a studio that prints the PDF itself downloads nothing', (
    tester,
  ) async {
    final printed = <String>[];
    final draft = OneDraft()..approved = true;
    final browser = await show(tester, draft);
    final page = tester.widget<EditorTools>(find.byType(EditorTools)).editor;
    final studio = Studio(
      browser: browser,
      client: draft.server.client,
      go: (_) {},
      printPdf: (id) async => printed.add(id),
    );
    // Not disposed: that would close the page's own desk.
    final editor = Editor(desk: page.desk, studio: studio);
    unawaited(downloadPdf(editor));
    await settle(tester);
    expect(printed, ['a']);
    expect(browser.downloads, isEmpty);
    // This test made the studio, so it stops it.
    unawaited(studio.close());
    await leave(tester);
  });

  test('the direction follows the first letter', () {
    expect(directionOf('12 abc'), TextDirection.ltr);
    expect(directionOf('- שלום'), TextDirection.rtl);
    expect(directionOf(''), TextDirection.ltr);
  });
}
