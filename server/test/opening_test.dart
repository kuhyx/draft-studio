/// POST /api/open and the POST twin of autosave: what the Flutter package calls.
library;

import 'package:draft_studio_server/src/apiutil.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/opening.dart';
import 'package:test/test.dart';

import 'support/app.dart';
import 'support/held_rig.dart';
import 'support/temp.dart';

const _seed = {
  'key': 'some-app/mail_one',
  'kind': 'mail',
  'to': 'a@b.c',
  'subject': 'S',
  'lang': 'pl',
  'brief': 'why',
  'text': 'Hi \u{1f600}',
};

Matcher _refuses(String code) =>
    throwsA(isA<ApiError>().having((e) => e.code, 'code', code));

Future<Json> _post(App app, String path, Json body) async {
  final (status, out) = await app.call('POST', '/api/$path', body);
  expect(status, 200, reason: '$out');
  return out! as Json;
}

Json _metaOf(Json state) => state['meta']! as Json;

void main() {
  test('the first open makes an editable draft from the seed', () async {
    final app = await startApp();
    final state = await _post(app, 'open', _seed);
    final meta = _metaOf(state);
    expect(
      (state['text'], meta['to'], meta['subject']),
      ('Hi \u{1f600}', 'a@b.c', 'S'),
    );
    expect(
      (meta['lang'], meta['brief'], meta['phase'], meta['key']),
      ('pl', 'why', 'editing', _seed['key']),
    );
    // UTF-16 units: the app wrote it, not kuhy.
    expect(state['claude'], [
      [0, 5],
    ]);
    await _post(app, 'drafts/${meta['id']}/approve', {'text': state['text']});
  });

  test('a later open never overwrites the text', () async {
    final app = await startApp();
    final id = _metaOf(await _post(app, 'open', _seed))['id'];
    await _post(app, 'drafts/$id/save', {
      'text': 'mine',
      'claude': <Object?>[],
      'base': 1,
    });
    final again = await _post(app, 'open', {
      ..._seed,
      'text': 'a newer app version',
      'to': 'x@y.z',
    });
    expect(
      (_metaOf(again)['id'], again['text'], _metaOf(again)['to']),
      (id, 'mine', 'a@b.c'),
    );
    expect(app.store.listDrafts(), hasLength(1));
  });

  test('a trashed draft opens fresh; an empty seed is fine', () async {
    final app = await startApp();
    const body = {'key': 'some-app/x', 'kind': 'text'};
    final state = await _post(app, 'open', body);
    expect((state['text'], _metaOf(state)['phase']), ('', 'editing'));
    expect(state['claude'], isEmpty);
    await app.call('DELETE', '/api/drafts/${_metaOf(state)['id']}');
    final fresh = await _post(app, 'open', body);
    expect(_metaOf(fresh)['id'], isNot(_metaOf(state)['id']));
  });

  test('a bad open makes nothing', () async {
    final app = await startApp();
    for (final (body, code) in <(Object, String)>[
      ([1], 'bad-key'),
      ({'kind': 'mail'}, 'bad-key'),
      ({..._seed, 'key': 'no-app'}, 'bad-key'),
      ({..._seed, 'kind': 'x'}, 'bad-kind'),
      ({..._seed, 'text': 3}, 'bad-open'),
    ]) {
      final (status, out) = await app.call('POST', '/api/open', body);
      expect(status, 400, reason: code);
      expect(out, {'error': code});
    }
    expect(app.store.listDrafts(), isEmpty);
    expect(() => openDraft(app.store, 1), _refuses('bad-key'));
  });

  test('the POST save keeps the stale check', () async {
    final app = await startApp();
    final id = _metaOf(await _post(app, 'open', _seed))['id'];
    final path = '/api/drafts/$id/save';
    final (first, _) = await app.call('POST', path, {'text': 'one', 'base': 1});
    expect(first, 200);
    final (status, out) = await app.call('POST', path, {
      'text': 'two',
      'base': 1,
    });
    final body = out! as Json;
    expect(
      (status, body['error'], (body['state']! as Json)['text']),
      (409, 'stale', 'one'),
    );
    expect((await app.call('GET', '/api/open')).$1, 404);
  });

  test('a listed draft opens by id and is trashed by POST', () async {
    final app = await startApp();
    final made = await _post(app, 'drafts', {'kind': 'text'});
    final id = made['id'];
    final state = await _post(app, 'open', {'id': id});
    expect(_metaOf(state)['phase'], 'brief');
    expect(state['holds'], isEmpty);
    expect(await _post(app, 'drafts/$id/delete', {}), {'ok': true});
    final (status, out) = await app.call('POST', '/api/open', {'id': id});
    expect(status, 404);
    expect(out, {'error': 'not-found'});
    expect(app.store.listDrafts(), isEmpty);
  });

  test('an open names the answers that wait', () async {
    final app = await startApp(launcher: FakeLauncher());
    final id = (await _post(app, 'drafts', {'kind': 'text'}))['id'];
    app.store.save(id! as String, {
      'text': save,
      'brief': 'Guide',
      'phase': 'editing',
    });
    final (status, out) = await app.call('POST', '/api/drafts/$id/propose', {
      'text': save,
      'from': 0,
      'to': save.length,
      'instruction': '[shot]',
    });
    expect(status, 202, reason: '$out');
    final waiting = ((out! as Json)['held']! as Json)['id'];
    expect((await _post(app, 'open', {'id': id}))['holds'], [waiting]);
  });

  test('the request span and the context', () {
    ownEnvironment();
    final store = tempStore();
    expect(span({'text': 'ab', 'from': 0, 'to': 2}), ('ab', 0, 2));
    for (final bad in <Json>[
      {},
      {'text': 'ab', 'from': true, 'to': 2},
      {'text': 'ab', 'from': 2, 'to': 1},
      {'text': 'ab', 'from': 0, 'to': 3},
    ]) {
      expect(() => span(bad), _refuses('bad-span'));
    }
    final error = ApiError(411, 'x', close: true);
    expect(('$error', error.headers), ('x', closing));
    final state = openDraft(store, {
      'key': 'app/one',
      'kind': 'text',
      'text': 'Hi',
    });
    _metaOf(state)['intake'] = [
      {'q': 'a', 'a': null},
      {'q': 'b', 'a': 'c'},
    ];
    final made = context(state, instruction: 'do');
    expect(made.text, 'Hi');
    expect(made.intake, hasLength(1));
    expect(made.instruction, 'do');
    expect(byKey(store, 'app/one'), _metaOf(state)['id']);
  });
}
