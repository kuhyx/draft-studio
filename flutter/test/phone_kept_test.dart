import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:draft_studio/draft_studio.dart';
import 'package:draft_studio/src/draft_session.dart';
import 'package:draft_studio/src/notice.dart';
import 'package:draft_studio/src/phone_pending.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phone_claude/phone_claude.dart';

import 'support/editor_screen.dart' hide seed;
import 'support/phone_rig.dart';

/// Lets the events that are due happen.
Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 10));

/// Holds every answer of the phone until [Completer.complete].
Completer<void> hold() {
  final gate = Completer<void>();
  phone.onAsk = (ask) async {
    await gate.future;
    return answerFor(ask);
  };
  return gate;
}

/// A session that the test itself lets go of.
Future<DraftSession> leaving({DraftSeed seed = mail}) async {
  final session = DraftSession(
    seed: seed,
    prefs: prefs,
    clock: () => now,
    phone: PhoneWriter(phone: phone),
  );
  await session.connect(pc.api);
  return session;
}

void main() {
  setUpPhone();

  test('an answer for a screen that is gone is kept', () async {
    final first = await leaving();
    cut();
    final gate = hold();
    final asked = first.ask('Why?', selection: two);
    await settle();
    first.dispose();
    gate.complete();
    expect(await asked, isNull);
    final again = await open();
    expect(again.asks.single.answer, 'Because.');
    expect(await again.resume(), isEmpty);
    expect(phone.asks, hasLength(1));
  });

  test('a question cut off is asked again under its id', () async {
    final first = await leaving();
    cut();
    final gate = hold();
    final asked = first.ask('Why?', selection: two);
    final changed = first.rewrite('Digits', selection: two);
    await settle();
    first.dispose();
    final again = await open();
    final resumed = again.resume();
    expect(again.jobs, [DraftJob.ask, DraftJob.rewrite]);
    expect(await again.resume(), isEmpty);
    gate.complete();
    expect(await resumed, isEmpty);
    await asked;
    await changed;
    expect(phone.asks.map((one) => one.id).toSet(), hasLength(2));
    expect(phone.asks, hasLength(4));
    expect(again.asks, hasLength(1));
    expect(again.proposals.single.replacement, '2');
    final last = await open();
    expect(last.asks, hasLength(1));
    expect(last.proposals, hasLength(1));
  });

  test('a start cut off goes on under both its ids', () async {
    final first = await leaving(seed: blank);
    pc
      ..phase = 'brief'
      ..text = '';
    await first.sync();
    cut();
    final gate = hold();
    final sent = first.sendBrief('A mail');
    await settle();
    first.dispose();
    final again = await open(seed: blank);
    final resumed = again.resume();
    gate.complete();
    expect(await resumed, isEmpty);
    await sent;
    expect(again.body.text, 'Dear Jan.');
    expect(phone.asks.map((one) => one.id).toSet(), hasLength(2));
  });

  test('what the phone refuses again is said once and dropped', () async {
    for (final bad in <Object>[
      const PhoneClaudeException('limit'),
      const FormatException('x'),
    ]) {
      final first = await leaving();
      cut();
      final gate = hold();
      unawaited(first.ask('Why $bad?', selection: two));
      await settle();
      first.dispose();
      phone.onAsk = (_) => throw bad;
      mend();
      final again = await open();
      expect(await again.resume(), [
        if (bad is FormatException)
          DraftNotice.phoneFailed
        else
          DraftNotice.phoneLimit,
      ]);
      expect(await again.resume(), isEmpty);
      gate.complete();
    }
  });

  test('without a phone nothing is asked again', () async {
    final session = await open(without: true);
    expect(await session.resume(), isEmpty);
  });

  test('a kept question of any other shape is left out', () {
    expect(Pending.read('x'), isNull);
  });

  test('a job on the PC is marked before it goes out', () async {
    final first = await leaving();
    final gate = Completer<void>();
    pc.rewrite = (_) => '2';
    pc.before = (path, _) async {
      if (path.endsWith('/propose')) await gate.future;
      return null;
    };
    final sent = first.rewrite('Digits', selection: two);
    await settle();
    first.dispose();
    cut();
    final again = await open();
    expect(
      await again.rewrite('Digits', selection: two),
      DraftNotice.pcMayHaveIt,
    );
    expect(phone.asks, isEmpty);
    gate.complete();
    await sent;
  });

  test('a long text never goes to the small model', () async {
    final session = await open(
      seed: DraftSeed(key: 'e/f', text: 'a ' * 4000),
    );
    cut();
    await session.rewrite('Shorter');
    expect(phone.asks.single.local, isNull);
    expect(phone.asks.single.engine, PhoneEngine.claude);
    phone.error = const PhoneClaudeException('offline');
    expect(await session.rewrite('Plainer'), DraftNotice.phoneTooLong);
    phone.error = const PhoneClaudeException('not_installed');
    expect(await session.ask('Why?'), DraftNotice.offline);
  });

  testWidgets('two taps before the first look send one brief', (tester) async {
    PhoneClaude.instance = phone;
    pc
      ..phase = 'brief'
      ..text = '';
    await show(tester, seed: blank);
    final gate = Completer<void>();
    // A new view of the same draft, whose first look does not end.
    await tester.pumpWidget(const SizedBox());
    pc.before = (_, _) async {
      await gate.future;
      return null;
    };
    await tester.pumpWidget(
      MaterialApp(
        theme: buildLightTheme(),
        home: Scaffold(
          body: DraftStudioView(seed: blank, link: link),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.enterText(field('What do you need?'), 'A mail');
    await tester.pump();
    final send = find.byTooltip('Send to Claude');
    await tester.tap(send);
    await tester.tap(send);
    await tester.pump();
    gate.complete();
    await tester.pumpAndSettle();
    expect(pc.calls.where((path) => path.endsWith('/brief')), hasLength(1));
  });

  testWidgets('the editor asks again and says what failed', (tester) async {
    PhoneClaude.instance = phone;
    final first = await leaving();
    cut();
    hold();
    unawaited(first.ask('Why?', selection: two));
    await tester.pump();
    first.dispose();
    mend();
    phone.onAsk = (_) => throw const PhoneClaudeException('limit');
    await show(tester, seed: mail);
    expect(find.text(DraftNotice.phoneLimit.text), findsOneWidget);
  });
}
