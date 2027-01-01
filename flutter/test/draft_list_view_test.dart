import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:design_system/testing.dart';
import 'package:draft_studio/draft_studio.dart';
import 'package:draft_studio/src/models.dart';
import 'package:draft_studio/src/notice.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/editor_screen.dart';
import 'support/fake_server.dart';

Future<void> showList(WidgetTester tester) =>
    showView(tester, DraftListView(link: link));

void main() {
  setUpScreen();

  testWidgets('lists the drafts and opens one', (tester) async {
    server
      ..text = 'Body'
      ..drafts = [
        item(subject: 'A mail', key: 'app/one'),
        item(id: 'd2', kind: 'text', preview: '\nFirst line\nnext'),
        item(id: 'd3', brief: 'What he needs'),
        item(id: 'd4'),
      ];
    await showList(tester);
    for (final title in ['A mail', 'First line', 'What he needs', 'Empty']) {
      expect(find.text(title), findsOneWidget);
    }
    await tester.tap(find.text('A mail'));
    await tester.pumpAndSettle();
    expect(controller(tester).text, 'Body');
    expect(server.calls, contains('open'));
    server.drafts.removeLast();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Empty'), findsNothing);
    await close(tester);
  });

  testWidgets('a system without its own back gets one in the tools', (
    tester,
  ) async {
    server.drafts = [item(subject: 'A mail')];
    await showList(tester);
    await tester.tap(find.text('A mail'));
    await tester.pumpAndSettle();
    expect(find.byType(AppBar), findsNothing);
    final back = find.byType(BackButton);
    expect(back, findsOneWidget);
    expect(
      tester.getTopLeft(back).dy,
      greaterThan(tester.getCenter(find.byType(EditableText).first).dy),
    );
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(find.byType(BackButton), findsNothing);
    await close(tester);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets('starts a mail and a text', (tester) async {
    server.phase = 'brief';
    await showList(tester);
    expect(find.text('Empty'), findsOneWidget);
    await tap(tester, 'Mail');
    expect(field('Brief'), findsOneWidget);
    await expectWcagAaa(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap(tester, 'Text');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(server.drafts.map((draft) => draft['kind']), ['text', 'mail']);
    server.before = (_, _) => reply({'error': 'server'}, 500);
    await tap(tester, 'Text');
    expect(find.text(DraftNotice.failed.text), findsOneWidget);
    expect(find.byType(BackButton), findsNothing);
    await close(tester);
  });

  testWidgets('puts a draft in the trash, once he is sure', (tester) async {
    SharedPreferences.setMockInitialValues({
      const DraftSeed.listed(id: 'd1', isMail: true).place: 'x',
      const DraftSeed(key: 'app/one', text: '').place: 'y',
    });
    server.drafts = [item(subject: 'A mail', key: 'app/one')];
    await showList(tester);
    await tap(tester, 'Trash');
    await expectWcagAaa(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('A mail'), findsOneWidget);
    await tap(tester, 'Trash');
    await tester.tap(find.text('Trash').last);
    await tester.pumpAndSettle();
    expect(find.text('Empty'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys(), {'draft_studio.list'});
    await close(tester);
  });

  testWidgets('keeps the last list while the PC is off', (tester) async {
    server.drafts = [item(subject: 'A mail')];
    await showList(tester);
    await close(tester);
    server.before = (_, _) => throw off;
    await showList(tester);
    expect(find.text('A mail'), findsOneWidget);
    expect(find.text(DraftNotice.offline.text), findsOneWidget);
    await expectWcagAaa(tester);
    server.before = (_, _) => reply({'drafts': 3});
    await tap(tester, 'Refresh');
    expect(find.text(DraftNotice.failed.text), findsOneWidget);
    link.state = LinkState.offline;
    await tap(tester, 'Refresh');
    expect(find.text(DraftNotice.offline.text), findsOneWidget);
    await close(tester);
  });

  testWidgets('forgets a kept list that it cannot read', (tester) async {
    SharedPreferences.setMockInitialValues({
      'draft_studio.list': '{"drafts":[1]}',
    });
    link.state = LinkState.signIn;
    await showList(tester);
    // The sign-in card is the only row: the kept list shows nothing.
    expect(find.byType(ListTile), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'Unsynced'), findsOneWidget);
    await tester.tap(find.byTooltip('Login'));
    await tester.pumpAndSettle();
    link.state = LinkState.open;
    server.drafts = [item(subject: 'A mail')];
    await tester.tap(find.text('Let me in'));
    await tester.pumpAndSettle();
    expect(find.text('A mail'), findsOneWidget);
    await close(tester);
  });

  testWidgets('leaving early is fine', (tester) async {
    final page = MaterialApp(
      theme: buildLightTheme(),
      home: Scaffold(body: DraftListView(link: link)),
    );
    await tester.pumpWidget(page);
    await close(tester);
    server.calls.clear();
    final wait = Completer<http.Response>();
    server.before = (_, _) => wait.future;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLightTheme(),
        home: Scaffold(body: DraftListView(link: link)),
      ),
    );
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    wait.complete(reply({'drafts': <Json>[]}));
    await tester.pumpAndSettle();
    expect(server.calls, ['drafts']);
  });
}
