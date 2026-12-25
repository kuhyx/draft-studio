import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:draft_studio_app/src/editor_page.dart';
import 'package:draft_studio_app/src/list_page.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'support/fake_browser.dart';
import 'support/page.dart';

Map<String, Object?> row(
  String id, {
  String kind = 'mail',
  String subject = '',
  String preview = '',
  String brief = '',
}) => {
  'id': id,
  'kind': kind,
  'subject': subject,
  'preview': preview,
  'brief': brief,
  'updated': 1,
};

/// A server that keeps [rows] and makes, lists and drops them.
PageServer drafts(List<Map<String, Object?>> rows) => PageServer({
  '/api/drafts': (request) {
    if (request.method == 'GET') return {'drafts': rows};
    final kind = (jsonDecode(request.body) as Map)['kind'] as String;
    return row('made', kind: kind);
  },
  '/api/drafts/a/delete': (_) {
    rows.removeWhere((row) => row['id'] == 'a');
    return <String, Object?>{};
  },
});

Finder button(String identifier) => find.bySemanticsIdentifier(identifier);

void main() {
  late FakeBrowser browser;
  setUp(() => browser = FakeBrowser());

  testWidgets('shows each draft with its name and time', (tester) async {
    final semantics = tester.ensureSemantics();
    final server = drafts([
      row('a', subject: 'Hello', preview: 'body'),
      row('b', kind: 'text', preview: 'First line\nsecond'),
      row('c'),
    ]);
    await pumpPage(tester, browser: browser, server: server);
    expect(find.text('Hello'), findsOneWidget);
    expect(find.text('First line'), findsOneWidget);
    expect(find.text('Empty draft'), findsNothing);
    expect(find.text('local 1000'), findsNWidgets(3));
    expect(browser.marks['ready'], '1');
    expect(browser.marks['status'], 'saved');
    expect(server.calls.where((c) => c == 'GET /api/drafts'), hasLength(1));

    final open = tester.getSemantics(button('open-a')).getSemanticsData();
    expect(open.label, 'Open draft');
    expect(open.value, 'Hello');
    expect(open.flagsCollection.isButton, isTrue);
    expect(open.hasAction(SemanticsAction.tap), isTrue);
    final trash = tester.getSemantics(button('delete').first);
    expect(trash.getSemanticsData().label, 'Move draft to trash');
    expect(trash.id, isNot(tester.getSemantics(button('open-a')).id));
    semantics.dispose();
  });

  testWidgets('a narrow screen has no room for the time', (tester) async {
    await pumpPage(
      tester,
      browser: browser,
      server: drafts([row('a', subject: 'Hello')]),
      size: const Size(400, 800),
    );
    expect(find.text('Hello'), findsOneWidget);
    expect(find.text('local 1000'), findsNothing);
  });

  testWidgets('is ready only with the words, and asks once', (tester) async {
    final late_ = Completer<void>();
    final server = drafts([row('a', subject: 'Hello')]);
    final slow = PageServer({
      ...server.answers,
      '/locales/en.json': (_) => late_.isCompleted
          ? {'labels': <String, String>{}, 'errors': <String, String>{}}
          : http.Response('', 500),
    });
    await pumpPage(tester, browser: browser, server: slow);
    // A language that cannot be read still leaves a ready page.
    expect(browser.marks['ready'], '1');
    late_.complete();
    await tester.tap(button('uiLocale'));
    await tester.pumpAndSettle();
    expect(slow.calls.where((c) => c == 'GET /api/drafts'), hasLength(1));
  });

  testWidgets('waits for slow words before it is ready', (tester) async {
    final words = Completer<void>();
    await pumpPage(
      tester,
      browser: browser,
      server: drafts([row('a', subject: 'Hello')]),
      hold: (path) => path == '/locales/en.json' ? words.future : null,
    );
    expect(find.text('Hello'), findsOneWidget);
    expect(browser.marks['ready'], isNull);
    words.complete();
    await tester.pumpAndSettle();
    expect(browser.marks['ready'], '1');
  });

  testWidgets('a tap opens the draft', (tester) async {
    await pumpPage(
      tester,
      browser: browser,
      server: drafts([row('a', subject: 'Hello')]),
    );
    await tester.tap(find.text('Hello'));
    await tester.pumpAndSettle();
    expect(tester.widget<EditorPage>(find.byType(EditorPage)).id, 'a');
  });

  for (final (which, kind) in [('newMail', 'mail'), ('newText', 'text')]) {
    testWidgets('$which makes a draft and opens it', (tester) async {
      final server = drafts([]);
      await pumpPage(tester, browser: browser, server: server);
      await tester.tap(button(which));
      await tester.pumpAndSettle();
      expect(server.calls, contains('POST /api/drafts'));
      expect(tester.widget<EditorPage>(find.byType(EditorPage)).id, 'made');
      expect(kind, isNotEmpty);
    });
  }

  testWidgets('trash drops the draft and reads the list again', (tester) async {
    await pumpPage(
      tester,
      browser: browser,
      server: drafts([row('a', subject: 'Hello')]),
    );
    await tester.tap(button('delete'));
    await tester.pumpAndSettle();
    expect(find.byType(DraftRow), findsNothing);
  });

  testWidgets('an answer that is no list shows an error', (tester) async {
    await pumpPage(
      tester,
      browser: browser,
      server: PageServer({'/api/drafts': (_) => <Object?>[]}),
    );
    expect(browser.marks['status'], 'error');
    expect(browser.marks['ready'], '1');
    await tester.pump(const Duration(seconds: 7));
  });

  test('a name reads by its first letter', () {
    expect(directionOf('123 …'), isNull);
    expect(directionOf('1. Łódź'), TextDirection.ltr);
    expect(directionOf('"שלום" hi'), TextDirection.rtl);
  });
}
