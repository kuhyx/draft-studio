import 'dart:convert';

import 'package:draft_studio/draft_studio.dart';
import 'package:draft_studio/src/draft_session.dart';
import 'package:draft_studio/src/models.dart';
import 'package:draft_studio/src/notice.dart';
import 'package:draft_studio/src/phone_items.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phone_claude/phone_claude.dart';
import 'package:phone_claude/testing.dart';

import 'support/editor_screen.dart' hide seed;
import 'support/fake_server.dart';
import 'support/phone_rig.dart';

void main() {
  setUpPhone();

  test('a PC that answers leaves the phone alone', () async {
    final session = await open();
    pc.rewrite = (_) => '2';
    expect(await session.ask('Why?', selection: two), isNull);
    expect(await session.rewrite('Digits', selection: two), isNull);
    expect(phone.asks, isEmpty);
  });

  test('a question answered on the phone lands once', () async {
    final session = await open();
    cut();
    expect(await session.ask('Why?', selection: two), isNull);
    expect(session.status, DraftStatus.offline);
    expect(session.asks.single.answer, 'Because.');
    expect(session.asks.single.by, AnsweredBy.phoneClaude);
    final sent = phone.asks.single;
    expect(sent.prompt, contains('one [[[SEL]]]two[[[/SEL]]] three'));
    expect(sent.local!.prompt, contains('[[[SEL]]]two[[[/SEL]]]'));

    // It waits on the device over a restart.
    final again = await open();
    expect(again.asks.single.question, 'Why?');

    mend();
    await again.sync();
    await again.sync();
    expect(pc.asks.single['answer'], 'Because.');
    expect(again.asks, hasLength(1));
    expect(handed(), 1);
  });

  test('a lost answer of the handover leaves no doubles', () async {
    final session = await open();
    cut();
    await session.ask('Why?', selection: two);
    await session.rewrite('Digits', selection: two);
    mend();
    pc.after = (path) {
      if (path.endsWith('/phone')) throw lost;
    };
    await session.sync();
    expect(session.status, DraftStatus.offline);
    mend();
    await session.sync();
    await session.sync();
    expect(pc.asks, hasLength(1));
    expect(pc.proposals, hasLength(1));
    expect(session.proposals, hasLength(1));
    expect(session.asks, hasLength(1));
  });

  test('a change of the phone can be taken, undone and made again', () async {
    final session = await open();
    cut();
    expect(await session.rewrite('Digits', selection: two), isNull);
    final proposal = session.proposals.single;
    expect((proposal.id, proposal.by), (-1, AnsweredBy.phoneClaude));
    expect(session.hunksOf(proposal), isNotEmpty);
    session.accept(proposal);
    expect(session.body.text, 'one 2 three');
    expect(session.proposals, isEmpty);
    session.undo();
    expect(session.body.text, text);
    expect(session.proposals, hasLength(1));
    session
      ..redo()
      ..undo();
    mend();
    await session.sync();
    expect(pc.proposals.single['replacement'], '2');
    expect(session.proposals.single.id, pc.proposals.single['id']);
    session.undo();
    expect(session.body.text, text);
  });

  test('an undo after the handover keeps the number of the server', () async {
    final session = await open();
    cut();
    await session.rewrite('Digits', selection: two);
    session.type('$text four');
    mend();
    await session.sync();
    final number = session.proposals.single.id;
    expect(number, greaterThan(0));
    session.undo();
    expect(session.proposals.map((one) => one.id), [number]);
  });

  test('a change that was decided offline does not go to the PC', () async {
    final session = await open();
    cut();
    await session.rewrite('Digits', selection: two);
    session.reject(session.proposals.single);
    mend();
    await session.sync();
    expect(handed(), 0);
    expect(pc.proposals, isEmpty);
  });

  test('a second change takes the place of the first', () async {
    final session = await open();
    pc.rewrite = (_) => 'deux';
    await session.rewrite('French', selection: two);
    cut();
    said['replacement'] = 'zwei';
    expect(await session.rewrite('German', selection: two), isNull);
    said['replacement'] = 'dwa';
    expect(await session.rewrite('Polish', selection: two), isNull);
    expect(session.proposals.single.replacement, 'dwa');
    expect(phone.asks.last.prompt, contains('zwei'));
    said['replacement'] = 'dwa';
    expect(
      await session.rewrite('Same', selection: two),
      DraftNotice.unchanged,
    );
    mend();
    await session.sync();
    expect(pc.proposals.single['replacement'], 'dwa');
    expect(session.proposals, hasLength(1));
  });

  test('what was edited meanwhile drops the answer of the phone', () async {
    final session = await open();
    cut();
    phone.onAsk = (ask) {
      session.type('other words');
      return answerFor(ask);
    };
    expect(
      await session.rewrite('Digits', selection: two),
      DraftNotice.dropped,
    );
    expect(session.proposals, isEmpty);
  });

  test('what the PC may have is kept from the phone', () async {
    var session = await open();
    pc.after = (path) {
      if (path.endsWith('/propose')) throw lost;
    };
    pc.rewrite = (_) => '2';
    expect(
      await session.rewrite('Digits', selection: two),
      DraftNotice.stillWorking,
    );
    cut();
    expect(
      await session.rewrite('Digits', selection: two),
      DraftNotice.pcMayHaveIt,
    );
    session = await open();
    expect(
      await session.rewrite('Digits', selection: two),
      DraftNotice.pcMayHaveIt,
    );
    expect(phone.asks, isEmpty);
    now = now.add(const Duration(minutes: 16));
    mend();
    await session.sync();
    cut();
    expect(await session.ask('Why?', selection: two), isNull);
    expect(
      await session.rewrite('Digits', selection: two),
      isNot(DraftNotice.pcMayHaveIt),
    );
  });

  test('a link that just dropped is seen before the job goes out', () async {
    final session = await open();
    expect(session.status, DraftStatus.saved);
    cut();
    expect(await session.ask('Why?', selection: two), isNull);
    expect(pc.calls.where((path) => path.endsWith('/ask')), isEmpty);
    expect(phone.asks, hasLength(1));
  });

  test('a job that never left may go on on the phone', () async {
    final session = await open();
    pc.before = (path, _) => path.endsWith('/ask') ? throw off : null;
    expect(await session.ask('Why?', selection: two), isNull);
    expect(phone.asks, hasLength(1));
    // The same without a phone.
    final plain = await open(without: true);
    expect(await plain.ask('Why?', selection: two), DraftNotice.offline);
  });

  test('the small model answers, fence and all', () async {
    final session = await open();
    cut();
    phone.onAsk = (ask) => PhoneAnswer(
      text: '```json\n{"replacement": "2", "needs_pc": true}\n```',
      engine: 'local',
    );
    expect(
      await session.rewrite('A shot', selection: two),
      DraftNotice.needsPc,
    );
    expect(session.proposals.single.by, AnsweredBy.phoneModel);
  });

  test('much text is not offered to the small model', () async {
    final session = await open();
    session.type('word ' * 400);
    await session.sync();
    cut();
    await session.ask('Why?');
    expect(phone.asks.single.local, isNull);
  });

  test('every failure of the phone is said', () async {
    final session = await open();
    cut();
    for (final (code, notice) in [
      ('not_installed', DraftNotice.offline),
      ('not_logged_in', DraftNotice.phoneLogin),
      ('limit', DraftNotice.phoneLimit),
      ('offline', DraftNotice.phoneOffline),
      ('not_set_up', DraftNotice.phoneSetup),
      ('no_local_model', DraftNotice.phoneNoModel),
      ('busy_update', DraftNotice.phoneUpdating),
      ('timeout', DraftNotice.phoneFailed),
    ]) {
      phone.error = PhoneClaudeException(code);
      expect(await session.ask('Why?', selection: two), notice);
    }
    phone.error = null;
    for (final bad in ['no json', '[1]', '{"x": 1}', '{"answer": 1}']) {
      phone.onAsk = (_) => PhoneAnswer(text: bad);
      expect(
        await session.ask('Why?', selection: two),
        DraftNotice.phoneFailed,
        reason: bad,
      );
    }
    expect(session.asks, isEmpty);
  });

  test('an invented picture is cut, a lost one comes back', () async {
    const writer = PhonePrompts();
    expect(
      writer.clean('See ![x](assets/no.png) here', owner: 'See here'),
      'See here',
    );
    expect(
      writer.clean(
        'New words',
        owner: 'Old\n\n![a](assets/a.png)',
        baselines: ['Old\n\n![a](assets/a.png)', ''],
      ),
      'New words\n\n![a](assets/a.png)',
    );
  });

  test('without a writer, and for what only the PC does', () async {
    final plain = await open(without: true);
    cut();
    expect(await plain.ask('Why?'), DraftNotice.offline);
    mend();
    final session = await open(writer: const PhoneWriter());
    PhoneClaude.instance = phone;
    cut();
    expect(await session.toGmail(), DraftNotice.needsPc);
    expect(await session.setApproved(approved: true), DraftNotice.offline);
    expect(await session.ask('Why?', selection: two), isNull);
    expect(phone.asks, hasLength(1));
  });

  test('an edit on the way moves the span of what waits', () async {
    final session = await open();
    cut();
    await session.ask('Why?', selection: two);
    session.type('one TWO three and');
    mend();
    await session.sync();
    expect(pc.asks.single['span'], 'TWO');
  });

  test('a change that lands nowhere is let go', () async {
    final session = await open();
    cut();
    await session.rewrite('Digits', selection: two);
    session.type('one TWO three');
    mend();
    await session.sync();
    expect(handed(), 0);
    expect(session.proposals, isEmpty);
  });

  test('an outcome of the server that is not ok shows the span', () async {
    final session = await open();
    cut();
    await session.ask('Why?', selection: two);
    mend();
    pc.phoneOutcome = 'gone';
    await session.sync();
    expect(session.asks, hasLength(1));
  });

  test('what the device keeps reads back, and junk does not', () {
    expect(PhoneItem.read({'job': 1}), isNull);
    expect(
      PhoneItem.read({
        'job': 'j',
        'by': 'desktop',
        'text': '',
        'from': 0,
        'to': 0,
        'words': '',
        'answer': '',
        'n': 0,
      }),
      isNull,
    );
    expect(PhoneStart.read({'job': 1}), isNull);
    expect(
      PhoneStart.read(
        jsonDecode(
          '{"job":"j","by":"desktop","brief":"","intake":[],"lang":"",'
          '"subject":"","text":""}',
        ),
      ),
      isNull,
    );
    expect(Begun.read(1), isNull);
  });

  testWidgets('the editor says that the phone answered', (tester) async {
    PhoneClaude.instance = phone;
    await show(tester);
    cut();
    link.state = LinkState.offline;
    await say(tester, 'Ask Claude a question', 'Why?');
    expect(find.byType(AnsweredByLabel), findsOneWidget);
    await close(tester);
  });
}
