import 'dart:async';

import 'package:draft_studio/src/draft_editor.dart';
import 'package:draft_studio/src/notice.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'support/editor_screen.dart';
import 'support/fake_server.dart';

void main() {
  setUpScreen();

  testWidgets('asks about the selection and shows the answer', (tester) async {
    await show(tester);
    controller(tester).selection = const TextSelection(
      baseOffset: 4,
      extentOffset: 7,
    );
    await tap(tester, 'Ask Claude a question');
    expect(find.text('two'), findsOneWidget);
    // The field lost the focus, so the mark is drawn by hand.
    expect(parts(tester)[1].$1, 'two');
    expect(parts(tester)[1].$2!.backgroundColor, isNotNull);
    await tap(tester, 'Send to Claude');
    expect(server.asks, isEmpty, reason: 'there is no question yet');
    await tester.enterText(find.byType(TextField).last, 'Why?');
    await tap(tester, 'Send to Claude');
    expect(server.asks.single['span'], 'two');
    expect(find.text('Because.'), findsOneWidget);
    expect(find.text('Why?'), findsOneWidget);
    expect(find.byTooltip('Send to Claude'), findsNothing);

    await say(tester, 'Ask Claude a question', 'And now?');
    // The newest answer comes first.
    expect(
      tester.getTopLeft(find.text('And now?')).dy,
      lessThan(tester.getTopLeft(find.text('Why?')).dy),
    );
    await close(tester);
  });

  testWidgets('a question can be about all, or not be asked', (tester) async {
    await show(tester);
    await tap(tester, 'Ask Claude a question');
    expect(find.text('The whole text'), findsOneWidget);
    await tap(tester, 'Cancel');
    expect(find.text('The whole text'), findsNothing);
    expect(server.asks, isEmpty);
    await close(tester);
  });

  testWidgets('says when a picture is missing in a change', (tester) async {
    await show(tester);
    server.before = (path, _) {
      if (!path.endsWith('propose')) return null;
      final id = server.propose(0, 3, 'ONE');
      return reply({
        'outcome': 'ok',
        'proposal': id,
        'stripped': ['assets/no.png'],
      });
    };
    await say(tester, 'Let Claude rewrite', 'With a picture');
    expect(find.text(DraftNotice.shotMissing.text), findsOneWidget);
    expect(find.text("Claude's changes"), findsOneWidget);
    // There is an answer, so nothing waits to be sent again.
    expect(find.byTooltip('Send to Claude'), findsNothing);
    await close(tester);
  });

  testWidgets('takes a change but for the words he left out', (tester) async {
    await show(tester);
    server.rewrite = (_) => 'ONE two THREE';
    await say(tester, 'Let Claude rewrite', 'Louder');
    expect(find.text("Claude's changes"), findsOneWidget);
    expect(parts(tester).first.$2!.decorationStyle, TextDecorationStyle.wavy);
    TapGestureRecognizer wordTap(String word) {
      TapGestureRecognizer? found;
      for (final rich in tester.widgetList<RichText>(find.byType(RichText))) {
        rich.text.visitChildren((span) {
          if (span
              case TextSpan(:final text, :final TapGestureRecognizer recognizer)
              when text == word) {
            found = recognizer;
          }
          return found == null;
        });
      }
      return found!;
    }

    wordTap('ONE').onTap!();
    await tester.pump();
    wordTap('THREE').onTap!();
    await tester.pump();
    final take = find.widgetWithIcon(IconButton, Icons.check);
    expect(tester.widget<IconButton>(take).onPressed, isNull);
    wordTap('THREE').onTap!();
    await tester.pump();
    await tap(tester, 'Take this change');
    expect(controller(tester).text, 'one two THREE');
    expect(find.text("Claude's changes"), findsNothing);
    await close(tester);
  });

  testWidgets("tells Claude's words from his own", (tester) async {
    await show(tester);
    await tester.enterText(field('Text'), 'one two three four');
    await tester.pump();
    final [claude, mine] = parts(tester);
    expect(claude.$1, 'one two three');
    expect(claude.$2!.color, isNotNull);
    expect(mine.$1, ' four');
    expect(mine.$2!.color, isNull);
    await close(tester);
  });

  testWidgets('drops a change, or asks for other words', (tester) async {
    await show(tester);
    controller(tester).selection = const TextSelection(
      baseOffset: 4,
      extentOffset: 7,
    );
    server.rewrite = (_) => '2';
    await say(tester, 'Let Claude rewrite', '');
    controller(tester).selection = const TextSelection.collapsed(offset: 0);
    await tap(tester, 'Ask for other words');
    expect(find.text('two'), findsOneWidget);
    server.rewrite = (request) => '${request['previous']}!';
    await tester.enterText(find.byType(TextField).last, 'Louder');
    await tap(tester, 'Send to Claude');
    expect(server.proposals.single['replacement'], '2!');
    await tap(tester, 'Drop this change');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(server.proposals, isEmpty);
    expect(server.text, 'one two three');
    await close(tester);
  });

  testWidgets('new words and a missing screenshot are named', (tester) async {
    await show(tester);
    server
      ..propose(3, 3, ' and a half')
      ..proposals.single['missing'] = ['shot'];
    await tester.pump(DraftEditor.every);
    await tester.pumpAndSettle();
    expect(find.byTooltip('A screenshot is missing here'), findsOneWidget);
    await tap(tester, 'Ask for other words');
    expect(find.text('The new words'), findsOneWidget);
    await close(tester);
  });

  testWidgets('leaves him where he types when Claude is ready', (tester) async {
    await show(tester);
    final wait = Completer<http.Response?>();
    server.before = (path, _) => path.endsWith('ask') ? wait.future : null;
    await tap(tester, 'Ask Claude a question');
    await tester.enterText(find.byType(TextField).last, 'Why?');
    await tester.tap(find.byTooltip('Send to Claude'));
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.tap(field('Text'));
    await tester.pump();
    wait.complete(null);
    await tester.pumpAndSettle();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.textContaining('Look below your text'), findsOneWidget);
    await close(tester);
  });

  testWidgets('keeps his words when Claude fails', (tester) async {
    await show(tester);
    server.before = (path, _) =>
        path.endsWith('propose') ? reply({'error': 'claude'}, 502) : null;
    await say(tester, 'Let Claude rewrite', 'Shorter');
    expect(find.text(DraftNotice.claude.text), findsOneWidget);
    expect(find.text('Shorter'), findsOneWidget);
    expect(find.byTooltip('Send to Claude'), findsOneWidget);
    await close(tester);
  });

  testWidgets('an answer after he left harms nobody', (tester) async {
    await show(tester);
    final wait = Completer<http.Response?>();
    server.before = (path, _) => path.endsWith('ask') ? wait.future : null;
    await tap(tester, 'Ask Claude a question');
    await tester.enterText(find.byType(TextField).last, 'Why?');
    await tester.tap(find.byTooltip('Send to Claude'));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    wait.complete(null);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
