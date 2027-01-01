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
    await tap(tester, 'Ask');
    expect(find.text('two'), findsOneWidget);
    // The field lost the focus, so the mark is drawn by hand.
    expect(parts(tester)[1].$1, 'two');
    expect(parts(tester)[1].$2!.backgroundColor, isNotNull);
    await tap(tester, 'Send');
    expect(server.asks, isEmpty, reason: 'there is no question yet');
    await tester.enterText(find.byType(TextField).last, 'Why?');
    await tap(tester, 'Send');
    expect(server.asks.single['span'], 'two');
    expect(find.text('Because.'), findsOneWidget);
    expect(find.text('Why?'), findsOneWidget);
    expect(find.byTooltip('Send'), findsNothing);

    await say(tester, 'Ask', 'And now?');
    // The newest answer comes first.
    expect(
      tester.getTopLeft(find.text('And now?')).dy,
      lessThan(tester.getTopLeft(find.text('Why?')).dy),
    );
    await close(tester);
  });

  testWidgets('a question can be about all, or not be asked', (tester) async {
    await show(tester);
    await tap(tester, 'Ask');
    expect(find.text('Everything'), findsOneWidget);
    await tap(tester, 'Cancel');
    expect(find.text('Everything'), findsNothing);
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
    await say(tester, 'Rewrite', 'With a picture');
    expect(find.text(DraftNotice.shotMissing.text), findsOneWidget);
    expect(find.text('Changes'), findsOneWidget);
    // There is an answer, so nothing waits to be sent again.
    expect(find.byTooltip('Send'), findsNothing);
    await close(tester);
  });

  testWidgets('takes a change but for the words he left out', (tester) async {
    await show(tester);
    server.rewrite = (_) => 'ONE two THREE';
    await say(tester, 'Rewrite', 'Louder');
    expect(find.text('Changes'), findsOneWidget);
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
    // The checkbox does what the tap on the word does.
    await tester.tap(find.text('“three” → “THREE”'));
    await tester.pump();
    await tap(tester, 'Accept');
    expect(controller(tester).text, 'one two THREE');
    expect(find.text('Changes'), findsNothing);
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
    await say(tester, 'Rewrite', '');
    controller(tester).selection = const TextSelection.collapsed(offset: 0);
    await tap(tester, 'Change');
    expect(find.text('two'), findsOneWidget);
    server.rewrite = (request) => '${request['previous']}!';
    await tester.enterText(find.byType(TextField).last, 'Louder');
    await tap(tester, 'Send');
    expect(server.proposals.single['replacement'], '2!');
    await tap(tester, 'Reject');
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
    expect(find.byTooltip('Missing'), findsOneWidget);
    await tap(tester, 'Change');
    expect(find.text('Insertion'), findsOneWidget);
    await close(tester);
  });

  testWidgets('leaves him where he types when Claude is ready', (tester) async {
    await show(tester);
    final wait = Completer<http.Response?>();
    server.before = (path, _) => path.endsWith('ask') ? wait.future : null;
    await tap(tester, 'Ask');
    await tester.enterText(find.byType(TextField).last, 'Why?');
    await tester.tap(find.byTooltip('Send'));
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.tap(field('Text'));
    await tester.pump();
    wait.complete(null);
    await tester.pumpAndSettle();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text('Answered'), findsOneWidget);
    await close(tester);
  });

  testWidgets('keeps his words when Claude fails', (tester) async {
    await show(tester);
    server.before = (path, _) =>
        path.endsWith('propose') ? reply({'error': 'claude'}, 502) : null;
    await say(tester, 'Rewrite', 'Shorter');
    expect(find.text(DraftNotice.claude.text), findsOneWidget);
    expect(find.text('Shorter'), findsOneWidget);
    expect(find.byTooltip('Send'), findsOneWidget);
    await close(tester);
  });

  testWidgets('an answer after he left harms nobody', (tester) async {
    await show(tester);
    final wait = Completer<http.Response?>();
    server.before = (path, _) => path.endsWith('ask') ? wait.future : null;
    await tap(tester, 'Ask');
    await tester.enterText(find.byType(TextField).last, 'Why?');
    await tester.tap(find.byTooltip('Send'));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    wait.complete(null);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
