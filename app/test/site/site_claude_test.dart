import 'package:draft_studio_app/src/site/site_claude.dart';
import 'package:draft_studio_app/src/site/site_drafts.dart';
import 'package:draft_studio_app/src/site/site_prompt.dart';
import 'package:draft_studio_app/src/site/site_sample.dart';
import 'package:draft_studio_app/src/site/site_store.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:flutter_test/flutter_test.dart';

Matcher _refused(String code) =>
    throwsA(isA<SiteError>().having((e) => e.code, 'code', code));

void main() {
  late SiteDrafts drafts;
  late SiteClaude claude;
  late List<(SiteCall, String)> asked;
  late List<Json? Function()> replies;

  setUp(() {
    asked = [];
    replies = [];
    drafts = SiteDrafts(
      MemoryStore(),
      now: () => 1,
      changed: (_) {},
      sample: (ts) => sampleRecord('en', ts),
    );
    claude = SiteClaude(drafts, (call, prompt) async {
      asked.add((call, prompt));
      return replies.removeAt(0)();
    });
  });

  Json? questions(List<String> list) => {'lang': 'pl', 'questions': list};

  test('brief asks questions, then the answers lead to a draft', () async {
    await drafts.create('a', 'mail');
    replies.add(() => questions(['Who?', 'When?']));
    final first = await claude.brief('a', {'brief': 'a party'});
    expect(first['questions'], ['Who?', 'When?']);
    final state = first['state']! as Json;
    expect((state['meta']! as Json)['phase'], 'intake');
    expect((state['meta']! as Json)['lang'], 'pl');

    replies
      ..add(() => questions([]))
      ..add(
        () => {
          'text': 'Hi\n\n![x](assets/none.png)\n\nBye',
          'subject': 'Party',
        },
      );
    final second = await claude.intake('a', {
      'answers': ['Ann'],
    });
    final done = second['state']! as Json;
    expect(done['text'], 'Hi\n\nBye');
    expect(done['claude'], [
      [0, 7],
    ]);
    expect((done['meta']! as Json)['subject'], 'Party');
    expect(second['stripped'], ['![x](assets/none.png)']);
    expect(asked.last.$2, contains('A: Ann'));
    final intake = (done['meta']! as Json)['intake']! as List<Object?>;
    expect(intake.map((i) => (i! as Json)['a']), ['Ann', '']);
  });

  test('after four rounds it drafts without asking again', () async {
    await drafts.create('a', 'text');
    replies.add(() => questions(['1']));
    await claude.brief('a', {'brief': 'b'});
    for (var round = 2; round <= 4; round++) {
      replies.add(() => questions(['$round']));
      await claude.intake('a', {
        'answers': ['x'],
      });
    }
    replies.add(() => {'text': '', 'subject': 'ignored'});
    final done = await claude.intake('a', {
      'answers': ['x'],
    });
    expect(asked.last.$1, SiteCall.draft);
    final state = done['state']! as Json;
    expect((state['meta']! as Json)['subject'], '');
    expect(state['claude'], isEmpty);
  });

  test('bad requests and a given-up chatbot are refused', () async {
    await expectLater(claude.brief('a', {'brief': ' '}), _refused('bad-brief'));
    await expectLater(claude.intake('a', {}), _refused('bad-answers'));
    const span = {'text': 'ab', 'from': 0, 'to': 1};
    await expectLater(claude.ask('a', {}), _refused('bad-span'));
    await expectLater(claude.ask('a', span), _refused('bad-question'));
    for (final (field, code) in [
      ('instruction', 'bad-instruction'),
      ('previous', 'bad-previous'),
      ('revises', 'bad-revises'),
    ]) {
      await expectLater(
        claude.propose('a', {...span, field: 1}),
        _refused(code),
      );
    }
    replies.add(() => null);
    await expectLater(
      claude.ask(sampleId, {...span, 'question': 'q'}),
      _refused('cancelled'),
    );
  });

  test('ask answers and records it, the text stays', () async {
    final before = (await drafts.read(sampleId))['text'];
    replies.add(() => {'answer': 'Yes.'});
    final entry = await claude.ask(sampleId, {
      'text': before,
      'from': 0,
      'to': 2,
      'question': 'Fine?',
    });
    expect(entry['span'], 'Hi');
    expect(entry['answer'], 'Yes.');
    final record = await drafts.read(sampleId);
    expect(record['text'], before);
    expect((record['meta']! as Json)['asks'], hasLength(1));
    final history = record['history']! as List<Object?>;
    expect(history.last, containsPair('type', 'ask'));
  });

  Json rewrite(String text, String span, [Json more = const {}]) {
    final from = text.indexOf(span);
    return {'text': text, 'from': from, 'to': from + span.length, ...more};
  }

  test('propose adds a pending change, and says why it cannot', () async {
    final text = (await drafts.read(sampleId))['text']! as String;
    replies.add(() => {'replacement': 'Hello all'});
    final ok = await claude.propose(sampleId, rewrite(text, 'Hi all'));
    expect(ok['outcome'], 'ok');
    expect(ok['proposal'], 2);

    replies.add(() => {'replacement': 'x'});
    final overlap = await claude.propose(sampleId, rewrite(text, 'Hi'));
    expect(overlap['outcome'], 'overlap');

    replies.add(() => {'replacement': 'x'});
    final stale = await claude.propose(
      sampleId,
      rewrite(text.replaceFirst('Hi all', 'Yo all'), 'Yo all'),
    );
    expect(stale['outcome'], 'stale');
  });

  test('a rewrite keeps the picture it was not asked to drop', () async {
    const text = 'a\n\n![c](assets/c.png)\n\nb';
    await drafts.save(sampleId, {'text': text});
    await drafts.store.put(assetKey(sampleId, 'c.png'), 'data:,');
    replies.add(() => {'replacement': 'z'});
    final out = await claude.propose(sampleId, rewrite(text, text));
    expect(out['replacement'], contains('![c](assets/c.png)'));
  });

  test('an answer whose made-up link cannot be cut is refused', () async {
    replies.add(() => {'replacement': '![![](assets/x.png)](assets/y.png)'});
    await expectLater(
      claude.propose(sampleId, {'text': 'ab', 'from': 0, 'to': 1}),
      _refused('claude'),
    );
  });
}
