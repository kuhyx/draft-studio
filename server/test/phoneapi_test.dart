/// What the phone wrote while this PC was away lands once, by its id, and
/// never over newer text.
library;

import 'package:draft_studio_server/src/approval.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:test/test.dart';

import 'support/app.dart';
import 'support/imgdata.dart';

const _text = 'alpha beta gamma delta';
const _job = '01ARZ3NDEKTSV4RRFFQ69G5FAV';
const _later = '01ARZ3NDEKTSV4RRFFQ69G5FAW';

List<Json> _list(Object? value) => (value! as List).cast<Json>();

Json _meta(Json state) => state['meta']! as Json;

void main() {
  late App app;

  setUp(() async => app = await startApp());

  String draft([String text = _text, String kind = 'text']) {
    final id = app.store.create(kind)['id']! as String;
    if (text.isNotEmpty) {
      app.store.save(id, {'text': text, 'phase': 'editing'});
    }
    return id;
  }

  Future<Answer> send(String id, Json body) => app.call(
    'POST',
    '/api/drafts/$id/phone',
    {'job': _job, 'by': 'phoneClaude', ...body},
  );

  Future<void> refused(
    String id,
    Json body, [
    String code = 'bad-phone',
  ]) async {
    final (status, out) = await send(id, body);
    expect(
      [status, out],
      [
        400,
        {'error': code},
      ],
      reason: '$body',
    );
  }

  Future<Json> land(String id, Json body) async {
    final (status, out) = await send(id, body);
    expect(status, 200, reason: '$out');
    return out! as Json;
  }

  Json ask([Json extra = const {}]) => {
    'kind': 'ask',
    'text': _text,
    'from': 6,
    'to': 10,
    'question': 'Why beta?',
    'answer': 'It comes second.',
    ...extra,
  };

  Json change([Json extra = const {}]) => {
    'kind': 'proposal',
    'text': _text,
    'from': 6,
    'to': 10,
    'instruction': 'shorter',
    'previous': '',
    'revises': <Object?>[],
    'replacement': 'B',
    ...extra,
  };

  Json start([Json extra = const {}]) => {
    'kind': 'start',
    'brief': 'Thank Ewa for the visit',
    'intake': [
      {'q': 'When was it?', 'a': 'On Monday', 'round': 0},
    ],
    'lang': 'en',
    'subject': 'Thank you',
    'text': 'Dear Ewa, thank you.',
    ...extra,
  };

  List<Json> noted(String id) => [
    for (final entry in app.store.history(id))
      if (entry['type'] == 'phone') entry,
  ];

  group('an answer to a question', () {
    test('lands once and says who wrote it', () async {
      final id = draft();
      final first = await land(id, ask());
      expect([first['outcome'], first['proposal']], ['ok', null]);
      final again = await land(id, ask({'answer': 'Another one'}));
      expect(again['outcome'], 'known');
      final [entry] = _list(_meta(again['state']! as Json)['asks']);
      expect(entry['answer'], 'It comes second.');
      expect([entry['by'], entry['span']], ['phoneClaude', 'beta']);
      expect((again['state']! as Json)['text'], _text);
    });

    test('needs a question, an answer and a span', () async {
      final id = draft();
      for (final (extra, code) in [
        (<String, Object?>{'question': ' '}, 'bad-phone'),
        (<String, Object?>{'question': 3}, 'bad-phone'),
        (<String, Object?>{'answer': null}, 'bad-phone'),
        (<String, Object?>{'to': 99}, 'bad-span'),
      ]) {
        await refused(id, ask(extra), code);
      }
      expect(_meta(app.store.get(id))['asks'], isEmpty);
    });
  });

  group('a proposal', () {
    test('lands once; the text stays', () async {
      final id = draft();
      final first = await land(id, change({'by': 'phoneModel'}));
      expect([first['outcome'], first['proposal']], ['ok', 1]);
      final again = await land(id, change({'replacement': 'other'}));
      expect([again['outcome'], again['proposal']], ['known', null]);
      final state = again['state']! as Json;
      expect(state['text'], _text);
      final [found] = _list(state['proposals']);
      expect([found['replacement'], found['by']], ['B', 'phoneModel']);
      final logged = app.store
          .history(id)
          .where((h) => h['type'] == 'proposal');
      expect(logged.single['by'], 'phoneModel');
    });

    test('moves with the text written since, and gives way to an edit in '
        'its span', () async {
      final id = draft();
      app.store.save(id, {'text': 'New. $_text'});
      final out = await land(id, change());
      final [found] = _list((out['state']! as Json)['proposals']);
      expect([found['from'], found['to']], [11, 15]);

      app.store.save(id, {'text': 'New. alpha BETA gamma delta'});
      final late = await land(id, change({'job': _later}));
      expect([late['outcome'], late['proposal']], ['stale', null]);
      final state = late['state']! as Json;
      expect(state['text'], 'New. alpha BETA gamma delta');
      expect(state['proposals'], isEmpty);
    });

    test('replaces the one it revises, or is gone with it', () async {
      final id = draft();
      final pid = (await land(id, change()))['proposal'];
      final body = change({
        'job': _later,
        'previous': 'B',
        'revises': [pid],
        'replacement': 'b2',
      });
      final out = await land(id, body);
      expect([out['outcome'], out['proposal']], ['ok', pid]);
      final [found] = _list((out['state']! as Json)['proposals']);
      expect([found['replacement'], found['rev']], ['b2', 2]);
      final late = await land(id, {
        ...body,
        'job': '${_later.substring(0, 25)}X',
        'revises': [9],
      });
      expect(late['outcome'], 'gone');
    });

    test('keeps who wrote it when an undo brings it back', () async {
      final id = draft();
      final out = await land(id, change());
      final [found] = _list((out['state']! as Json)['proposals']);
      app.store.save(id, {
        'drop': [found['id']],
      });
      Json back(Object? by) => app.store.save(id, {
        'revive': [
          {...found, 'by': by},
        ],
      });
      expect(
        _list(back('phoneClaude')['proposals']).single['by'],
        'phoneClaude',
      );
      app.store.save(id, {
        'drop': [found['id']],
      });
      expect(_list(back('nobody')['proposals']).single, isNot(contains('by')));
    });

    test('keeps the pictures of its span and takes no screenshot', () async {
      final id = draft();
      final name = app.store.addAsset(id, 'shot.png', png());
      final text = 'One\n\n![](assets/$name)\n\nTwo';
      app.store.save(id, {'text': text});
      final out = await land(
        id,
        change({
          'text': text,
          'from': 0,
          'to': text.length,
          'replacement': 'First\n\n[[[IMG:new]]]\n\nSecond',
        }),
      );
      expect(out['outcome'], 'ok');
      final [found] = _list((out['state']! as Json)['proposals']);
      expect(found['replacement'], contains('![](assets/$name)'));
      expect(found['replacement'], isNot(contains('[[[')));
      expect(found, isNot(contains('missing')));
    });

    test('with a link that cannot be cleaned is gone, and kept in the '
        'history', () async {
      final id = draft();
      final body = change({'replacement': 'A ![a](x.png unclosed'});
      for (var i = 0; i < 2; i++) {
        final out = await land(id, body);
        expect([out['outcome'], out['proposal']], ['gone', null]);
        expect((out['state']! as Json)['proposals'], isEmpty);
      }
      final [entry] = noted(id);
      expect(entry['replacement'], body['replacement']);
      expect(entry['why'], contains('x.png'));
    });
  });

  group('a start', () {
    test('with open questions, then its first text', () async {
      final id = draft('', 'mail');
      final open = [
        {'q': 'When was it?', 'a': null, 'round': 0},
      ];
      final body = start({'intake': open, 'text': '', 'subject': ''});
      final asked = await land(id, body);
      expect(asked['outcome'], 'ok');
      final waiting = asked['state']! as Json;
      expect(waiting['text'], '');
      expect(_meta(waiting)['phase'], 'intake');
      expect(_meta(waiting)['intake'], open);
      expect(_meta(waiting)['lang'], 'en');
      final version = _meta(waiting)['version'];
      final again = await land(id, body);
      expect(again['outcome'], 'known');
      expect(_meta(again['state']! as Json)['version'], version);

      final out = await land(id, start({'job': _later, 'lang': 'pl'}));
      expect([out['outcome'], out['proposal']], ['ok', null]);
      final state = out['state']! as Json;
      expect(state['text'], 'Dear Ewa, thank you.');
      expect(state['claude'], [
        [0, 20],
      ]);
      final meta = _meta(state);
      expect(meta['phase'], 'editing');
      expect(meta['subject'], 'Thank you');
      expect([meta['brief'], meta['lang']], ['Thank Ewa for the visit', 'en']);
      expect(_list(meta['intake']).single['a'], 'On Monday');
      expect(meta['by'], 'phoneClaude');
      // Read and approved, or rewritten: no model's text any more.
      final read = approve(app.store, id, 'Dear Ewa, thank you.');
      expect(_meta(read).containsKey('by'), isFalse);

      app.store.save(id, {'text': 'Mine now.'});
      final late = await land(id, start({'job': _later}));
      expect(late['outcome'], 'known');
      expect((late['state']! as Json)['text'], 'Mine now.');
      expect((late['state']! as Json)['proposals'], isEmpty);
    });

    test('forgets its model once his own words replace all', () async {
      final id = draft('', 'mail');
      final first = await land(id, start({'by': 'phoneModel'}));
      expect(_meta(first['state']! as Json)['by'], 'phoneModel');
      final kept = app.store.save(id, {'subject': 'Hi'});
      expect(_meta(kept)['by'], 'phoneModel');
      final mine = app.store.save(id, {'text': 'Mine.', 'claude': <Object?>[]});
      expect(_meta(mine).containsKey('by'), isFalse);
    });

    test('keeps in the history the brief it replaces', () async {
      final id = draft('');
      app.store.save(id, {'brief': 'Written on the PC'});
      await land(id, start());
      final [entry] = noted(id);
      expect(entry['before'], {
        'brief': 'Written on the PC',
        'intake': <Object?>[],
      });
    });

    test('is a proposal where a text stands already', () async {
      final id = draft();
      const own = 'See ![](https://kuhy.pl/a.png)';
      final out = await land(id, start({'brief': own, 'text': own}));
      expect([out['outcome'], out['proposal']], ['ok', 1]);
      final state = out['state']! as Json;
      expect(state['text'], _text);
      expect(_meta(state)['brief'], '');
      final [found] = _list(state['proposals']);
      expect([found['from'], found['to']], [0, _text.length]);
      expect([found['replacement'], found['by']], [own, 'phoneClaude']);
      final [entry] = noted(id);
      expect([entry['brief'], entry['by']], [own, 'phoneClaude']);
      expect(_list(entry['intake']).single['a'], 'On Monday');
      expect(entry, isNot(contains('before')));
    });

    test('is a proposal where kuhy emptied his text', () async {
      final id = draft();
      app.store.save(id, {'text': ''});
      final state = (await land(id, start()))['state']! as Json;
      expect(state['text'], '');
      expect(
        _list(state['proposals']).single['replacement'],
        startsWith('Dear'),
      );
    });

    test('without a text is gone where one stands already', () async {
      final id = draft();
      final before = app.store.get(id);
      for (var i = 0; i < 2; i++) {
        final out = await land(id, start({'text': ''}));
        expect(out['outcome'], 'gone');
        final state = out['state']! as Json;
        expect(state['text'], before['text']);
        expect(_meta(state)['version'], _meta(before)['version']);
      }
      expect(noted(id), hasLength(1));
    });

    test('needs a brief, rounds and texts', () async {
      final id = draft('');
      for (final extra in [
        {'brief': ' '},
        {'brief': null},
        {'intake': 'none'},
        {
          'intake': [
            {'q': 'When?'},
          ],
        },
        {'lang': null},
        {'subject': 1},
        {'text': null},
      ]) {
        await refused(id, start(extra.cast()));
      }
      expect(_meta(app.store.get(id))['brief'], '');
      expect(noted(id), isEmpty);
    });
  });

  test('refuses a body that is not from the phone', () async {
    final id = draft();
    for (final extra in <Json>[
      {'job': 'short'},
      {'job': null},
      {'by': 'claude'},
      {'by': null},
      {'kind': 'save'},
    ]) {
      await refused(id, ask(extra));
    }
    expect((await send('0123456789ab', ask())).$1, 404);
  });
}
