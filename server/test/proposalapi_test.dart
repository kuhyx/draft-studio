/// Proposals on the server: landing, accept, reject, revise, restart, feed.
library;

import 'package:draft_studio_server/src/apiutil.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/proposalapi.dart';
import 'package:draft_studio_server/src/store.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/app.dart';
import 'support/held_rig.dart';

const _text = 'alpha beta gamma delta';
const _first = 'alpha beta gamma';

Matcher _refuses(int status, String code) => throwsA(
  isA<ApiError>()
      .having((e) => e.status, 'status', status)
      .having((e) => '$e', 'code', code),
);

List<Json> _list(Object? value) => (value! as List).cast<Json>();

void main() {
  late App app;
  late int bumps;

  setUp(() async {
    app = await startApp(launcher: FakeLauncher());
    bumps = 0;
    app.store.feed.changes.listen((_) => bumps++);
  });

  String draft([String text = _text]) {
    final id = app.store.create('text')['id']! as String;
    app.store.save(id, {'text': text, 'phase': 'editing'});
    return id;
  }

  Future<Answer> propose(String id, Json body) =>
      app.call('POST', '/api/drafts/$id/propose', body);

  Future<Json> ask(String id, String needle, [Json extra = const {}]) async {
    final text = app.store.get(id)['text']! as String;
    final start = text.indexOf(needle);
    final (status, out) = await propose(id, {
      'text': text,
      'from': start,
      'to': start + needle.length,
      'instruction': '',
      ...extra,
    });
    expect(status, 200, reason: '$out');
    return out! as Json;
  }

  Future<Json> read(String id, [String tail = '']) async {
    final (status, out) = await app.call('GET', '/api/drafts/$id$tail');
    expect(status, 200, reason: '$out');
    return out! as Json;
  }

  Future<List<Json>> pending(String id) async =>
      _list((await read(id))['proposals']);

  Future<Answer> send(String id, int pid, String action, [Json? body]) =>
      app.call(
        'POST',
        '/api/drafts/$id/proposals/$pid/$action',
        body ?? <String, Object?>{},
      );

  Future<Json> done(String id, int pid, String action, [Json? body]) async {
    final (status, out) = await send(id, pid, action, body);
    expect(status, 200, reason: '$out');
    return out! as Json;
  }

  Future<Json> put(String id, Json body) async {
    final (status, out) = await app.call('PUT', '/api/drafts/$id', body);
    expect(status, 200, reason: '$out');
    return out! as Json;
  }

  Object? version(Json state) => (state['meta']! as Json)['version'];

  test('the route takes a numbered proposal', () {
    final match = route.firstMatch('/api/drafts/ab/proposals/3/accept')!;
    expect([match[1], match[2], match[3]], ['ab', '3', 'accept']);
    expect(route.hasMatch('/api/drafts/a/proposals/x/accept'), isFalse);
  });

  test('a proposal is stored with the draft and survives a restart', () async {
    final id = draft();
    final out = await ask(id, _first);
    expect([out['outcome'], out['proposal']], ['ok', 1]);
    final [found] = await pending(id);
    expect(
      [
        for (final k in ['id', 'from', 'to', 'replacement', 'rev']) found[k],
      ],
      [1, 0, 16, 'alpha 2 gamma better', 1],
    );
    expect(app.store.get(id)['text'], _text);
    final again = Store(p.join(app.root, 'data'));
    expect(again.get(id)['proposals'], [found]);
  });

  test('a job lands once, also when it is run again', () {
    final id = draft();
    final asked = <String, Object?>{'text': _text, 'from': 0, 'to': 5};
    expect(land(app.store, id, asked, 'Alpha', job: 'j1')['outcome'], 'ok');
    expect(land(app.store, id, asked, 'Alpha', job: 'j1')['outcome'], 'known');
  });

  test('accept applies the replacement, tints it, tells the feed', () async {
    final id = draft();
    await ask(id, _first);
    final before = (bumps, version(app.store.get(id))! as int);
    final state = await done(id, 1, 'accept', {'rev': 1});
    expect(state['text'], 'alpha 2 gamma better delta');
    expect(state['proposals'], isEmpty);
    expect(state['claude'], [
      [0, 20],
    ]);
    expect(state['gone'], {'1': 'accepted'});
    expect(version(state), before.$2 + 1);
    expect(bumps, greaterThan(before.$1));
    expect(app.store.history(id).last['type'], 'accept');
  });

  test('accepting some hunks keeps the proposal for the rest', () async {
    final id = draft();
    await ask(id, _first);
    var state = await done(id, 1, 'accept', {
      'rev': 1,
      'text': 'alpha 2 gamma',
    });
    expect(state['text'], 'alpha 2 gamma delta');
    expect(state['claude'], [
      [0, 13],
    ]);
    final [left] = _list(state['proposals']);
    expect([left['from'], left['to'], left['rev']], [0, 13, 2]);
    expect(left['replacement'], 'alpha 2 gamma better');
    state = await done(id, 1, 'accept', {'rev': 2});
    expect(state['text'], 'alpha 2 gamma better delta');
    expect(state['proposals'], isEmpty);
  });

  test('accepting text equal to the span changes nothing', () async {
    final id = draft();
    await ask(id, _first);
    final before = bumps;
    final state = await done(id, 1, 'accept', {'text': _first});
    expect(state['text'], _text);
    expect(state['proposals'], hasLength(1));
    expect(bumps, before);
  });

  test('accept moves the later proposals along', () async {
    final id = draft();
    await ask(id, _first);
    await ask(id, 'delta');
    final [first, second] = await pending(id);
    final state = await done(id, first['id']! as int, 'accept');
    final [moved] = _list(state['proposals']);
    expect(moved['id'], second['id']);
    final text = state['text']! as String;
    expect(text.substring(moved['from']! as int, moved['to']! as int), 'delta');
  });

  test('accept counts UTF-16 units like the editor', () async {
    final id = draft('😀 $_text');
    expect((await ask(id, _first))['outcome'], 'ok');
    expect((await pending(id)).first['from'], 3);
    final state = await done(id, 1, 'accept');
    expect(state['text'], '😀 alpha 2 gamma better delta');
    expect(state['claude'], [
      [3, 23],
    ]);
  });

  test('reject drops it, or only the hunks left out', () async {
    final id = draft();
    await ask(id, _first);
    var state = await done(id, 1, 'reject', {'replacement': _first});
    expect(state['proposals'], isEmpty);
    expect(state['gone'], {'1': 'rejected'});
    await ask(id, _first, {'instruction': 'shout'});
    final pid = (await pending(id)).single['id']! as int;
    state = await done(id, pid, 'reject', {'replacement': 'ALPHA beta gamma'});
    expect(_list(state['proposals']).first['replacement'], 'ALPHA beta gamma');
    expect(state['text'], _text);
    state = await done(id, pid, 'reject');
    expect(state['proposals'], isEmpty);
    expect(state['text'], _text);
  });

  test('a resolve with an old rev is a 409 with the current state', () async {
    final id = draft();
    await ask(id, _first);
    await done(id, 1, 'reject', {'replacement': 'ALPHA beta gamma'});
    final (status, body) = await send(id, 1, 'accept', {'rev': 1});
    final answer = body! as Json;
    expect([status, answer['error']], [409, 'stale']);
    final state = answer['state']! as Json;
    expect(_list(state['proposals']).first['rev'], 2);
    expect(state['text'], _text);
  });

  test('resolve errors', () async {
    final id = draft();
    await ask(id, _first);
    final accept = '/api/drafts/$id/proposals/1/accept';
    expect((await send(id, 7, 'accept')).$1, 404);
    expect((await send(id, 1, 'accept', {'text': 5})).$1, 400);
    expect(
      (await send(id, 1, 'reject', {
        'replacement': ['x'],
      })).$1,
      400,
    );
    expect((await app.call('POST', accept, [1])).$1, 400);
    expect((await app.call('GET', accept)).$1, 404);
    expect((await send('0' * 12, 1, 'accept')).$1, 404);
    expect(
      () => resolve(app.store, id, 1, 'accept', [1]),
      _refuses(400, 'bad-json'),
    );
  });

  test('an edit in a span drops it, one before it shifts the other', () async {
    final id = draft();
    await ask(id, _first);
    await ask(id, 'delta');
    final base = version(app.store.get(id));
    var state = await put(id, {
      'text': _text.replaceFirst('beta', 'bXta'),
      'base': base,
    });
    final [kept] = _list(state['proposals']);
    final text = state['text']! as String;
    expect(text.substring(kept['from']! as int, kept['to']! as int), 'delta');
    expect(state['gone'], {'1': 'stale'});
    state = await put(id, {'text': 'NEW $text'});
    expect(_list(state['proposals']).first['from'], (kept['from']! as int) + 4);
  });

  test('an answer for a span edited meanwhile is dropped as stale', () async {
    final id = draft();
    app.store.save(id, {'text': _text.replaceFirst('beta', 'bXta')});
    final body = {'text': _text, 'from': 0, 'to': 16, 'instruction': ''};
    final (status, out) = await propose(id, body);
    final answer = out! as Json;
    expect(
      [status, answer['outcome'], answer['proposal']],
      [200, 'stale', null],
    );
    expect(await pending(id), isEmpty);
    final (_, moved) = await propose(id, {...body, 'from': 17, 'to': 22});
    expect((moved! as Json)['outcome'], 'ok');
  });

  test('landing keeps a proposal and notes the job', () {
    final id = draft();
    const asked = {'text': _text, 'from': 6, 'to': 10};
    final landed = land(app.store, id, asked, '2', job: 'j1', missing: ['k']);
    expect(landed, {'outcome': 'ok', 'proposal': 1});
    expect(app.store.landed(id, 'j1'), isTrue);
    app.store.save(id, {'text': _text.replaceFirst('beta', 'bXta')});
    expect(land(app.store, id, asked, '2', job: 'j2'), {
      'outcome': 'stale',
      'proposal': null,
    });
    expect(app.store.landed(id, 'j2'), isTrue);
  });

  test('a revision keeps its id; vanished or overlapped is dropped', () async {
    final id = draft();
    await ask(id, _first);
    final out = await ask(id, _first, {
      'instruction': 'shout',
      'revises': [1],
    });
    expect([out['outcome'], out['proposal']], ['ok', 1]);
    final [found] = await pending(id);
    expect(
      [found['id'], found['rev'], found['replacement']],
      [1, 2, 'ALPHA BETA GAMMA'],
    );
    final gone = await ask(id, _first, {
      'revises': [9],
    });
    expect(gone['outcome'], 'gone');
    expect((await ask(id, 'gamma delta'))['outcome'], 'overlap');
    expect(await pending(id), hasLength(1));
  });

  test('a bad revises is a 400', () async {
    final id = draft();
    const body = {'text': _text, 'from': 0, 'to': 5};
    for (final revises in <Object>[
      ['1'],
      1,
    ]) {
      expect((await propose(id, {...body, 'revises': revises})).$1, 400);
    }
  });

  test('a released held answer lands once, whoever polls', () async {
    final id = app.store.create('text')['id']! as String;
    app.store.save(id, {'text': save, 'brief': 'Guide', 'phase': 'editing'});
    final (status, out) = await propose(id, {
      'text': save,
      'from': 0,
      'to': save.length,
      'instruction': '[shot]',
    });
    expect(status, 202, reason: '$out');
    final hold = (out! as Json)['held']! as Json;
    expect(await pending(id), isEmpty);
    var before = bumps;
    await read(id, '/held');
    await read(id, '/held');
    expect(bumps, before);
    before = bumps;
    final rid = _list(hold['requests']).first['id'];
    final (granted, answer) = await app.call(
      'POST',
      '/api/captures/$rid/grant',
      <String, Object?>{},
    );
    expect(granted, 200, reason: '$answer');
    expect(bumps, greaterThan(before));
    final [found] = await pending(id);
    expect(found['replacement'], contains('assets/'));
    final [released] = _list((await read(id, '/held'))['released']);
    expect([released['outcome'], released['proposal']], ['ok', found['id']]);
    await read(id, '/held');
    expect(await pending(id), hasLength(1));
  });

  test('a save revives what an undo brought back and drops it again', () async {
    final id = draft();
    await ask(id, _first);
    final [first] = await pending(id);
    var state = await put(id, {'text': ''});
    expect(state['proposals'], isEmpty);
    expect(state['gone'], {'1': 'stale'});
    final back = {
      for (final k in ['id', 'rev', 'from', 'to', 'replacement']) k: first[k],
    };
    state = await put(id, {
      'text': _text,
      'revive': [back],
    });
    final [revived] = _list(state['proposals']);
    expect(revived, containsPair('id', 1));
    for (final k in ['from', 'to', 'replacement']) {
      expect(revived[k], first[k]);
    }
    expect(revived['rev'], (first['rev']! as int) + 1);
    expect(state['gone'], isEmpty);
    state = await put(id, {
      'drop': [1],
    });
    expect(state['proposals'], isEmpty);
    expect(state['gone'], {'1': 'rejected'});
    state = await put(id, {
      'revive': [
        {...back, 'rev': 2},
      ],
    });
    expect([for (final x in _list(state['proposals'])) x['id']], [1]);
  });

  test('revive skips what never went away or no longer fits', () async {
    final id = draft();
    await ask(id, _first);
    final [first] = await pending(id);
    final item = {
      for (final k in ['id', 'rev', 'from', 'to', 'replacement']) k: first[k],
    };
    var state = await put(id, {
      'revive': [
        {...item, 'id': 9},
      ],
    });
    expect([for (final x in _list(state['proposals'])) x['id']], [1]);
    await done(id, 1, 'accept');
    state = await put(id, {
      'revive': [item],
    });
    expect(state['proposals'], isEmpty);
    for (final bad in <Json>[
      {
        'revive': [
          {'id': 'x'},
        ],
      },
      {'drop': '1'},
    ]) {
      expect((await app.call('PUT', '/api/drafts/$id', bad)).$1, 400);
    }
  });
}
