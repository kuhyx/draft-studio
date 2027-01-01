import 'package:design_system/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:draft_studio/draft_studio.dart';
import 'package:draft_studio/src/draft_editor.dart';
import 'package:draft_studio/src/models.dart';
import 'package:draft_studio/src/notice.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/editor_screen.dart';
import 'support/fake_server.dart';

const listed = DraftSeed.listed(id: 'd1', isMail: true);

Json question(String text, {String? answer, int round = 0}) => {
  'q': text,
  'a': answer,
  'round': round,
};

void main() {
  setUpScreen();

  testWidgets('from the brief over questions to the text', (tester) async {
    server
      ..phase = 'brief'
      ..start = (server) {
        server
          ..phase = 'intake'
          ..intake = [
            question('To whom?', answer: ''),
            question('Since when?', answer: 'May'),
            question('How long?', round: 1),
            question('Why?', round: 1),
          ];
        return {'questions': <Object?>[], 'state': server.state};
      };
    await show(tester, seed: listed);
    expect(field('Text'), findsNothing);
    expect(find.byTooltip('Approve'), findsNothing);
    final send = find.byTooltip('Send');
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(server.brief, '');
    await tester.enterText(field('Brief'), ' A mail to Jan ');
    await tester.pump();
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(server.brief, 'A mail to Jan');
    expect(find.text('Unanswered'), findsOneWidget);
    expect(find.text('May'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'A week');
    // Looking for news leaves the answer alone.
    await tester.pump(DraftEditor.every);
    await tester.pumpAndSettle();
    server.start = (server) => {...FakeServer().start(server), 'partial': true};
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(server.intake.map((q) => q['a']), ['', 'May', 'A week', '']);
    expect(controller(tester).text, 'First text.');
    expect(find.text(DraftNotice.shotMissing.text), findsOneWidget);
    await close(tester);
  });

  testWidgets('a first text may wait for a permission', (tester) async {
    server
      ..phase = 'brief'
      ..brief = 'said before'
      ..start = (_) => {
        'held': {'id': 'h1'},
      };
    await show(tester, seed: listed);
    expect(find.text('said before'), findsOneWidget);
    await tap(tester, 'Send');
    expect(find.text(DraftNotice.held.text), findsOneWidget);
    server.before = (path, _) =>
        path.endsWith('brief') ? reply({'error': 'claude'}, 502) : null;
    await tap(tester, 'Send');
    expect(find.text(DraftNotice.claude.text), findsOneWidget);
    await close(tester);
  });

  testWidgets('the language can be set, or left', (tester) async {
    await show(tester);
    await more(tester, 'Language');
    await tester.enterText(find.byType(TextField).last, 'xx');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await more(tester, 'Language');
    await expectWcagAaa(tester);
    await tester.enterText(find.byType(TextField).last, 'de');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(server.lang, 'de');
    server
      ..lang = 'pl'
      ..version = server.version + 1;
    await tester.pump(DraftEditor.every);
    await tester.pumpAndSettle();
    await more(tester, 'Language');
    final field = tester.widget<EditableText>(find.byType(EditableText).last);
    expect(field.controller.text, 'pl');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    await close(tester);
  });

  testWidgets('a draft that was never here needs the PC', (tester) async {
    server.before = (_, _) => throw off;
    await show(tester, seed: listed);
    expect(find.text('Offline'), findsOneWidget);
    expect(find.byTooltip('More'), findsNothing);
    server.before = (_, _) => reply({'error': 'not-found'}, 404);
    await tester.pump(DraftEditor.every);
    await tester.pumpAndSettle();
    expect(find.text('Gone'), findsOneWidget);
    await close(tester);
    link.state = LinkState.signIn;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLightTheme(),
        home: Scaffold(
          body: DraftStudioView(seed: listed, link: link),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.byType(AppProgress), findsOneWidget);
    await close(tester);
  });
}
