import 'dart:convert';

import 'package:draft_studio/draft_studio.dart';
import 'package:draft_studio/src/draft_session.dart';
import 'package:draft_studio/src/notice.dart';
import 'package:draft_studio/src/phone_items.dart';
import 'package:draft_studio/src/working_copy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phone_claude/phone_claude.dart';

import 'support/editor_screen.dart' hide seed;
import 'support/fake_server.dart';
import 'support/phone_rig.dart';

void main() {
  setUpPhone();

  test('the phone hears the answers that the PC got', () async {
    pc
      ..write(text)
      ..intake = [
        {'q': 'To whom?', 'a': 'Ola', 'round': 0},
        {'q': 'When?', 'a': null, 'round': 0},
      ];
    final session = await open();
    cut();
    await session.ask('Why?', selection: two);
    expect(phone.asks.single.prompt, contains('Ola'));
  });

  test('a change of the phone is shown after a restart', () async {
    final session = await open();
    cut();
    await session.rewrite('Digits', selection: two);
    final again = await open();
    expect(again.proposals.single.replacement, '2');
    expect(again.proposals.single.by, AnsweredBy.phoneClaude);
  });

  test('a second change lands beside one in a text that moved', () async {
    final session = await open();
    cut();
    await session.rewrite('Digits', selection: two);
    phone.onAsk = (ask) {
      session.type('zero one two three');
      return answerFor(ask);
    };
    await session.rewrite('Again', selection: (8, 13));
    expect(session.proposals, hasLength(2));
  });

  test('an undo step outlives the handover of its changes', () async {
    final session = await open();
    cut();
    await session.rewrite('Digits', selection: two);
    await session.rewrite('Again', selection: (8, 13));
    session.reject(session.proposals.last);
    mend();
    await session.sync();
    session.undo();
    expect(session.proposals, hasLength(2));
  });

  test('a change rejected on its way is rejected on the PC', () async {
    final session = await open();
    cut();
    await session.rewrite('Digits', selection: two);
    mend();
    pc.before = (path, _) {
      if (path.endsWith('/phone')) session.reject(session.proposals.single);
      return null;
    };
    await session.sync();
    await session.sync();
    expect(session.proposals, isEmpty);
    expect(session.body.text, text);
  });

  test('a start that the PC does not take is dropped once', () async {
    pc
      ..phase = 'brief'
      ..write('')
      ..phoneOutcome = 'dropped';
    final session = await open(seed: blank);
    cut();
    await session.sendBrief('A mail');
    mend();
    await session.sync();
    await session.sync();
    expect(handed(), 1);
  });

  test('a tab that is gone hands over what the phone wrote', () async {
    final session = await open();
    cut();
    await session.ask('Why?', selection: two);
    await session.rewrite('Digits', selection: two);
    session.reject(session.proposals.single);
    session.undo();
    final kept = prefs.getString(mail.place)!;
    await prefs.clear();
    pc.before = null;
    final other = await open();
    cut();
    await other.absorb([kept, kept]);
    expect(other.asks, hasLength(1));
    expect(other.proposals.single.replacement, '2');
    expect(
      jsonDecode(prefs.getString(mail.place)!),
      isA<Map<String, Object?>>(),
    );
  });

  test('a picture link that cannot be cut fails the answer', () async {
    final session = await open();
    cut();
    said['replacement'] = 'A ![a](x.png unclosed';
    expect(
      await session.rewrite('Digits', selection: two),
      DraftNotice.phoneFailed,
    );
  });

  testWidgets('a change of the phone says who made it', (tester) async {
    PhoneClaude.instance = phone;
    await show(tester);
    server..before = (_, _) => throw off;
    link.state = LinkState.offline;
    await say(tester, 'Let Claude rewrite', 'Digits');
    expect(find.byType(AnsweredByLabel), findsOneWidget);
    await close(tester);
  });

  testWidgets('a text that the phone drafted says so', (tester) async {
    PhoneClaude.instance = phone;
    server
      ..phase = 'brief'
      ..write('');
    await show(tester);
    server.before = (_, _) => throw off;
    link.state = LinkState.offline;
    await tester.enterText(find.byType(TextField).first, 'A mail');
    await tester.pump();
    await tester.tap(find.byTooltip('Send to Claude'));
    await tester.pumpAndSettle();
    expect(find.byType(AnsweredByLabel), findsOneWidget);
    await close(tester);
  });
}
