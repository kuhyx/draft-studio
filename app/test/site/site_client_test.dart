import 'dart:convert';
import 'dart:typed_data';

import 'package:draft_studio_app/src/site/site_claude.dart';
import 'package:draft_studio_app/src/site/site_client.dart';
import 'package:draft_studio_app/src/site/site_drafts.dart';
import 'package:draft_studio_app/src/site/site_sample.dart';
import 'package:draft_studio_app/src/site/site_store.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _png = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 1];

void main() {
  late SiteClient client;
  var ids = 0;

  setUp(() {
    ids = 0;
    final drafts = SiteDrafts(
      MemoryStore(),
      now: () => 1,
      changed: (_) {},
      sample: (ts) => sampleRecord('en', ts),
    );
    client = SiteClient(
      drafts: drafts,
      claude: SiteClaude(
        drafts,
        (call, _) async => {
          'lang': 'en',
          'questions': <Object?>[],
          'text': 'T',
          'subject': 'S',
          'answer': 'A',
          'replacement': 'R',
        },
      ),
      files: MockClient((r) async => http.Response('{"at":"${r.url}"}', 200)),
      digest: (_) async => 'abcdef0123456789',
      newId: () => 'id${++ids}',
      build: 'b1',
    );
  });

  Future<http.Response> get(String path) => client.get(Uri.parse(path));

  Future<http.Response> post(String path, [Json body = const {}]) =>
      client.post(Uri.parse(path), body: jsonEncode(body));

  Future<Json> json(Future<http.Response> response, [int status = 200]) async {
    final answer = await response;
    expect(answer.statusCode, status, reason: answer.body);
    return jsonDecode(answer.body) as Json;
  }

  Future<String> error(Future<http.Response> response, int status) async =>
      (await json(response, status))['error']! as String;

  const sample = '/api/drafts/$sampleId';

  test('version, locales and the word files', () async {
    expect(await json(get('/version')), {'build': 'b1'});
    expect(await json(get('/api/version')), {'build': 'b1'});
    expect((await json(get('/api/locales')))['locales'], ['en', 'pl']);
    expect((await json(get('/locales/en.json')))['at'], 'locales/en.json');
  });

  test('list, create, read, delete', () async {
    final made = await json(post('/api/drafts', {'kind': 'mail'}));
    expect(made['id'], 'id1');
    final list = (await json(get('/api/drafts')))['drafts']! as List<Object?>;
    expect(list, hasLength(2));
    final state = await json(get('/api/drafts/id1'));
    expect(state['approved'], isFalse);
    expect(
      (await json(get('/api/drafts/id1/history')))['versions'],
      isNotEmpty,
    );
    expect(await json(post('/api/drafts/id1/delete')), {'ok': true});
    expect(await error(get('/api/drafts/id1'), 404), 'not-found');
  });

  test('every step of a draft has its route', () async {
    final text = (await json(get(sample)))['text']! as String;
    final saved = await json(post('$sample/save', {'text': '$text!'}));
    expect(saved['text'], '$text!');
    final stale = await json(post('$sample/save', {'base': 0}), 409);
    expect(stale['error'], 'stale');
    expect(stale['state'], containsPair('text', '$text!'));
    expect((await json(post('$sample/restore', {'v': 0})))['text'], text);
    final approved = await json(post('$sample/approve', {'text': text}));
    expect(approved['approved'], isTrue);
    expect((await json(post('$sample/unapprove')))['approved'], isFalse);
    final span = {'text': text, 'from': 0, 'to': 2, 'question': 'q'};
    expect((await json(post('$sample/ask', span)))['answer'], 'A');
    expect((await json(post('$sample/propose', span)))['outcome'], 'ok');
    final briefed = await json(post('$sample/brief', {'brief': 'b'}));
    expect(briefed['state'], containsPair('text', 'T'));
    await json(post('$sample/intake', {'answers': <String>[]}));
  });

  test('open by id, by key, and by a new key', () async {
    final known = await json(post('/api/open', {'id': sampleId}));
    expect(known['holds'], isEmpty);
    const seed = {'key': 'app/one', 'kind': 'text', 'text': 'hello'};
    final made = await json(post('/api/open', seed));
    expect(made['claude'], [
      [0, 5],
    ]);
    final again = await json(post('/api/open', seed));
    expect((again['meta']! as Json)['id'], 'id1');
    final empty = await json(
      post('/api/open', {'key': 'app/two', 'kind': 'mail'}),
    );
    expect(empty['claude'], isEmpty);
    expect(await error(post('/api/open', {'key': 'no'}), 400), 'bad-key');
    expect(
      await error(post('/api/open', {'key': 'a/b', 'to': 1}), 400),
      'bad-open',
    );
  });

  test('pictures are stored under the server names', () async {
    Future<Json> upload(Object? name, List<int> bytes) => json(
      post('$sample/assets', {'name': name, 'data': base64Encode(bytes)}),
    );
    final first = await upload('dir/My cat!.PNG', _png);
    expect(first['name'], 'My-cat-abcdef012345.png');
    expect(first['md'], '![](assets/My-cat-abcdef012345.png)');
    expect((await upload(null, _png))['name'], 'image-abcdef012345.png');
    expect(
      (await upload('${'x' * 70}.gif', _png))['name'],
      '${'x' * 60}-abcdef012345.png',
    );
    final jpeg = await upload('a.jpeg', [0xff, 0xd8, 0xff, 0]);
    expect(jpeg['name'], endsWith('.jpeg'));

    final read = await get('$sample/assets/${first['name']}');
    expect(read.bodyBytes, _png);
    expect(read.headers['content-type'], 'image/png');
    expect(await error(get('$sample/assets/none.png'), 404), 'not-found');
    expect(await error(get('$sample/assets/%2e%2e'), 404), 'not-found');

    for (final data in [
      1,
      '***',
      base64Encode([1, 2]),
    ]) {
      expect(
        await error(post('$sample/assets', {'data': data}), 400),
        'bad-image',
      );
    }
    final big = base64Encode(Uint8List(10 * 1024 * 1024 + 1));
    expect(
      await error(post('$sample/assets', {'data': big}), 413),
      'too-large',
    );
  });

  test('only an approved draft prints', () async {
    await expectLater(
      client.printable(sampleId),
      throwsA(isA<SiteError>().having((e) => e.code, 'code', 'bad-phase')),
    );
    final added = await json(
      post('$sample/assets', {'name': 'p.png', 'data': base64Encode(_png)}),
    );
    final text = 'Hi ${added['md']}';
    await json(post('$sample/save', {'text': text}));
    await json(post('$sample/approve', {'text': text}));
    final (title, html) = await client.printable(sampleId);
    expect(title, 'Sample: the garden meetup');
    expect(html, contains('data:image/png;base64,'));
  });

  test('what needs a PC says so', () async {
    expect(await json(get('$sample/held')), {
      'held': <Object?>[],
      'released': <Object?>[],
    });
    expect(await json(post('$sample/held', {'collect': <String>[]})), {
      'ok': true,
    });
    for (final answer in [
      post('$sample/held', {'retry': 'h'}),
      post('$sample/gmail'),
      post('$sample/held/h/login'),
      post('/api/captures/r/grant'),
      get('/api/captures/r/shot'),
      get('$sample/export.pdf'),
    ]) {
      expect(await error(answer, 501), 'server');
    }
  });

  test('unknown and malformed requests are refused', () async {
    expect(await error(get('/api/nothing'), 404), 'not-found');
    expect(await error(post('$sample/nothing'), 404), 'not-found');
    for (final body in ['[1]', '{']) {
      final answer = client.post(Uri.parse('$sample/save'), body: body);
      expect(await error(answer, 400), 'bad-json');
    }
    expect(
      await error(post('$sample/save', {'drop': 'x'}), 400),
      'bad-request',
    );
  });
}
