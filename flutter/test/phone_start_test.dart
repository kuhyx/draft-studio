import 'package:draft_studio/draft_studio.dart';
import 'package:draft_studio/src/draft_session.dart';
import 'package:draft_studio/src/models.dart';
import 'package:draft_studio/src/notice.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phone_claude/phone_claude.dart';

import 'support/fake_server.dart';
import 'support/phone_rig.dart';

void main() {
  setUpPhone();

  Future<DraftSession> starting() async {
    pc
      ..phase = 'brief'
      ..write('');
    return await open(seed: blank);
  }

  test('a start on the phone: questions, then the text', () async {
    var session = await starting();
    cut();
    said['questions'] = ['To whom?', 'Since when?'];
    expect(await session.sendBrief('A mail'), isNull);
    expect(session.phase, DraftPhase.intake);
    expect(session.startedBy, AnsweredBy.phoneClaude);
    expect(session.brief, 'A mail');
    expect(session.intake.map((one) => one.text), ['To whom?', 'Since when?']);
    session = await open(seed: blank);
    expect(session.intake, hasLength(2));
    said['questions'] = <Object?>[];
    expect(await session.sendAnswers(['Jan', 'May']), isNull);
    expect(session.phase, DraftPhase.written);
    expect(
      (session.body.text, session.subject, session.lang),
      ('Dear Jan.', 'About May', 'en'),
    );
    mend();
    await session.sync();
    await session.sync();
    expect(
      (pc.text, pc.brief, pc.subject),
      ('Dear Jan.', 'A mail', 'About May'),
    );
    expect(pc.proposals, isEmpty);
    expect(session.body.text, 'Dear Jan.');
    expect(session.startedBy, AnsweredBy.phoneClaude);
    expect(handed(), 1);
  });

  test('the phone asks four rounds at most', () async {
    final session = await starting();
    cut();
    said['questions'] = ['More?'];
    await session.sendBrief('A mail');
    for (var round = 0; round < 4; round++) {
      expect(await session.sendAnswers(['yes']), isNull);
    }
    expect(session.body.text, 'Dear Jan.');
    expect(phone.asks, hasLength(5));
  });

  test('open questions of the phone reach the PC', () async {
    final session = await starting();
    cut();
    said['questions'] = ['To whom?'];
    await session.sendBrief('A mail');
    mend();
    await session.sync();
    expect(pc.phase, 'intake');
    expect(pc.intake.single['q'], 'To whom?');
    expect(session.startedBy, isNull);
  });

  test('questions that are no list give a failure', () async {
    final session = await starting();
    cut();
    said['questions'] = 'none';
    expect(await session.sendBrief('A mail'), DraftNotice.phoneFailed);
  });

  test('typing while the phone drafts is kept', () async {
    final session = await starting();
    cut();
    phone.onAsk = (ask) {
      if ((ask.schema!['properties']! as Map).containsKey('text')) {
        session.type('mine');
      }
      return answerFor(ask);
    };
    expect(await session.sendBrief('A mail'), DraftNotice.dropped);
    expect(session.body.text, 'mine');
  });

  test('a text that the PC got meanwhile stays', () async {
    final session = await starting();
    cut();
    await session.sendBrief('A mail');
    mend();
    pc.write('Newer text.');
    await session.sync();
    await session.sync();
    expect(pc.text, 'Newer text.');
    expect(session.body.text, 'Newer text.');
    expect(pc.proposals.single['replacement'], 'Dear Jan.');
    expect(session.subject, '');
  });

  test('a start that may have arrived is not continued', () async {
    final session = await starting();
    cut();
    await session.sendBrief('A mail');
    mend();
    pc.after = (path) {
      if (path.endsWith('/phone')) throw lost;
    };
    await session.sync();
    cut();
    expect(await session.sendBrief('Another'), DraftNotice.pcMayHaveIt);
    mend();
    await session.sync();
    await session.sync();
    expect(pc.text, 'Dear Jan.');
    expect(session.body.text, 'Dear Jan.');
    expect(pc.proposals, isEmpty);
  });

  test('a start that never left can go on', () async {
    final session = await starting();
    cut();
    said['questions'] = ['To whom?'];
    await session.sendBrief('A mail');
    pc.before = (path, _) => path.endsWith('/phone') ? throw off : null;
    await session.sync();
    cut();
    said['questions'] = <Object?>[];
    expect(await session.sendAnswers(['Jan']), isNull);
    expect(session.body.text, 'Dear Jan.');
  });

  test('an older server: the start and the rest wait', () async {
    pc.before = (path, _) =>
        path.endsWith('/phone') ? reply({'error': 'not-found'}, 404) : null;
    final session = await starting();
    pc.before = (_, _) => throw off;
    await session.sendBrief('A mail');
    pc.before = (path, _) =>
        path.endsWith('/phone') ? reply({'error': 'not-found'}, 404) : null;
    await session.sync();
    await session.sync();
    expect(pc.text, 'Dear Jan.');
    cut();
    await session.ask('Why?');
    pc.before = (path, _) =>
        path.endsWith('/phone') ? reply({'error': 'not-found'}, 404) : null;
    await session.sync();
    expect(session.status, DraftStatus.saved);
    expect(session.asks, hasLength(1));
    // After its update the server takes them, and no text comes in twice.
    mend();
    await session.sync();
    await session.sync();
    expect(pc.text, 'Dear Jan.');
    expect(session.body.text, 'Dear Jan.');
    expect(session.asks, hasLength(1));
    expect(
      [for (final one in session.proposals) one.replacement],
      everyElement('Dear Jan.'),
      reason: 'never an old text',
    );
  });

  test('another refusal of the route is told', () async {
    final session = await open();
    cut();
    await session.ask('Why?');
    pc.before = (path, _) =>
        path.endsWith('/phone') ? reply({'error': 'bad-phone'}, 400) : null;
    await session.sync();
    expect(session.status, DraftStatus.refused);
    expect(session.refusal, 'bad-phone');
  });
}
