/// HTTP API over the store and the fake Claude and Gmail.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:draft_studio_server/src/claude.dart';
import 'package:draft_studio_server/src/claude_fake.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:test/test.dart';

import 'support/app.dart';

final class _AlwaysAsks extends FakeClaude {
  @override
  Future<Json> intake(Context ctx) async => {
    'lang': 'en',
    'questions': <Object?>['again?'],
  };
}

Json _obj(Answer answer) => answer.$2! as Json;

Future<String> _draft(App app, [String kind = 'text']) async =>
    _obj(await app.call('POST', '/api/drafts', {'kind': kind}))['id']!
        as String;

/// Sends raw bytes and returns all the server says.
Future<String> _raw(App app, String request) async {
  final socket = await Socket.connect('127.0.0.1', app.port);
  socket.write(request);
  final answer = await utf8.decodeStream(socket);
  socket.destroy();
  return answer;
}

void main() {
  late App app;

  setUp(() async => app = await startApp());

  test('static files and the version', () async {
    expect(await app.call('GET', '/'), (200, '<html>list abc123</html>'));
    expect((await app.call('GET', '/d/?id=x')).$2, '<html>editor</html>');
    expect((await app.call('GET', '/app.js')).$1, 200);
    expect((await app.call('GET', '/nope.js')).$1, 404);
    expect((await app.call('GET', '/../secret')).$1, 404);
    expect(_obj(await app.call('GET', '/version')), {'build': 'abc123'});
  });

  test('the service worker carries the build id', () async {
    expect(await app.call('GET', '/sw.js'), (200, "const BUILD = 'abc123'"));
    final response = await app.open('GET', '/sw.js');
    expect(
      response.headers.value('content-type'),
      startsWith('text/javascript'),
    );
    expect(response.headers.value('cache-control'), 'no-store');
    // Nothing the Python server did not send.
    expect(response.headers.value('server'), isNull);
    expect(response.headers.value('x-frame-options'), isNull);
    await response.drain<void>();
  });

  test('an unread body is not taken for the next request', () async {
    for (final route in ['grant', 'deny']) {
      final head =
          'POST /api/captures/none/$route HTTP/1.1\r\n'
          'Host: 127.0.0.1:${app.port}\r\nContent-Length: 2\r\n\r\n{}';
      final answer = await _raw(
        app,
        '${head}GET /version HTTP/1.1\r\nHost: 127.0.0.1:${app.port}\r\n'
        'Connection: close\r\n\r\n',
      );
      expect(answer, contains('{"build": "abc123"}'));
    }
  });

  test('host and origin checks', () async {
    expect(
      (await app.call('GET', '/version', null, {'Host': 'evil.com'})).$1,
      403,
    );
    final post = await app.call(
      'POST',
      '/api/drafts',
      {'kind': 'text'},
      {'Origin': 'http://evil.com'},
    );
    expect(post.$1, 403);
    for (final origin in [
      'null',
      '',
      'http://127.0.0.1:${app.port}.evil.com',
    ]) {
      final answer = await app.call('GET', '/version', null, {
        'Origin': origin,
      });
      expect(answer.$1, 403, reason: origin);
    }
    for (final host in ['127.0.0.1', 'LOCALHOST:${app.port}']) {
      final answer = await _raw(
        app,
        'GET /version HTTP/1.1\r\nHost: $host\r\nConnection: close\r\n\r\n',
      );
      expect(answer, startsWith('HTTP/1.1 403'), reason: host);
    }
    final ok = await app.call(
      'POST',
      '/api/drafts',
      {'kind': 'text'},
      {'Origin': 'http://localhost:${app.port}'},
    );
    expect(ok.$1, 200);
  });

  test('locales', () async {
    expect(_obj(await app.call('GET', '/api/locales')), {
      'locales': ['en', 'pl'],
    });
    expect(_obj(await app.call('GET', '/locales/pl.json')), {'dir': 'ltr'});
    expect((await app.call('GET', '/locales/zz.json')).$1, 404);
    Directory('${app.root}/locales').deleteSync(recursive: true);
    expect(_obj(await app.call('GET', '/api/locales')), {
      'locales': <Object?>[],
    });
  });

  test('draft crud and autosave', () async {
    final mail = await _draft(app, 'mail');
    final text = await _draft(app);
    expect((await app.call('POST', '/api/drafts', {'kind': 'x'})).$1, 400);
    expect((await app.call('POST', '/api/drafts', [1])).$1, 400);
    final listing = _obj(await app.call('GET', '/api/drafts'));
    expect(
      {for (final d in listing['drafts']! as List) (d as Json)['id']},
      {mail, text},
    );
    final url = '/api/drafts/$mail';
    final saved = _obj(
      await app.call('PUT', url, {
        'text': 'hi',
        'claude': <Object?>[],
        'to': 'a@b.c',
      }),
    );
    expect(saved['text'], 'hi');
    final bad = await app.call('PUT', url, {
      'claude': [
        [2, 1],
      ],
    });
    expect(bad.$1, 400);
    expect((await app.call('PUT', url, {'base': true})).$1, 400);
    final stale = await app.call('PUT', url, {'base': 0, 'text': 'x'});
    expect(stale.$1, 409);
    expect(_obj(stale)['error'], 'stale');
    expect((_obj(await app.call('GET', url))['meta']! as Json)['to'], 'a@b.c');
    final history = _obj(await app.call('GET', '$url/history'));
    expect(history['versions'], hasLength(2));
    final restored = _obj(await app.call('POST', '$url/restore', {'v': 0}));
    expect(restored['text'], '');
    expect((await app.call('POST', '$url/restore', {'v': 77})).$1, 404);
    for (final v in <Object>['1', 1.5, true]) {
      expect((await app.call('POST', '$url/restore', {'v': v})).$1, 200);
    }
    expect(
      (await app.call('POST', '$url/restore', <String, Object?>{})).$1,
      404,
    );
    expect((await app.call('POST', '$url/save', {'text': 'relay'})).$1, 200);
    expect((await app.call('POST', '$url/delete', {})).$1, 200);
    expect((await app.call('DELETE', '/api/drafts/$text')).$1, 200);
    expect((await app.call('GET', '/api/drafts/$text')).$1, 404);
    expect((await app.call('GET', '/api/nothing')).$1, 404);
    expect((await app.call('PATCH', '/api/drafts')).$1, 501);
  });

  test('a fault in a request ends its connection, not the server', () async {
    final id = await _draft(app);
    for (final v in <Object?>[null, 'x']) {
      await expectLater(
        app.call('POST', '/api/drafts/$id/restore', {'v': v}),
        throwsA(isA<IOException>()),
      );
    }
    expect((await app.call('GET', '/version')).$1, 200);
  });

  test('a bad json body', () async {
    final response = await app.open(
      'POST',
      '/api/drafts',
      bytes: utf8.encode('{oops'),
    );
    expect(response.statusCode, 400);
    await response.drain<void>();
  });

  test('intake rounds, then the draft', () async {
    final url = '/api/drafts/${await _draft(app, 'mail')}';
    final r1 = _obj(
      await app.call('POST', '$url/brief', {'brief': 'Napisz maila [2rounds]'}),
    );
    expect(r1['questions'], isNotEmpty);
    expect(((r1['state']! as Json)['meta']! as Json)['lang'], 'pl');
    final r2 = _obj(
      await app.call('POST', '$url/intake', {
        'answers': ['Ania', 'ciepło'],
      }),
    );
    expect(r2['questions'], hasLength(1));
    final r3 = _obj(
      await app.call('POST', '$url/intake', {
        'answers': ['piątek'],
      }),
    );
    expect(r3['questions'], isEmpty);
    final state = r3['state']! as Json;
    final text = state['text']! as String;
    final meta = state['meta']! as Json;
    expect(text, contains('Ania'));
    expect(state['claude'], [
      [0, text.length],
    ]);
    expect(meta['subject'], startsWith('[pl]'));
    expect(meta['phase'], 'editing');
    final wrong = await app.call('POST', '$url/intake', {
      'answers': [1],
    });
    expect(wrong.$1, 400);
  });

  test('intake keeps your subject', () async {
    final url = '/api/drafts/${await _draft(app, 'mail')}';
    await app.call('PUT', url, {'subject': 'Mine', 'subjectAuthor': 'you'});
    final r = _obj(
      await app.call('POST', '$url/brief', {'brief': 'hello [noq]'}),
    );
    final state = r['state']! as Json;
    expect((state['meta']! as Json)['subject'], 'Mine');
    expect(state['text'], startsWith('Draft for'));
  });

  test('intake round cap', () async {
    final capped = await startApp(claude: _AlwaysAsks());
    final url = '/api/drafts/${await _draft(capped)}';
    var r = _obj(await capped.call('POST', '$url/brief', {'brief': 'x'}));
    for (var i = 0; i < 10 && (r['questions']! as List).isNotEmpty; i++) {
      r = _obj(
        await capped.call('POST', '$url/intake', {
          'answers': ['a'],
        }),
      );
    }
    expect(r['questions'], isEmpty);
    expect((r['state']! as Json)['text'], isNotEmpty);
  });

  test('ask and propose', () async {
    final url = '/api/drafts/${await _draft(app)}';
    await app.call('PUT', url, {
      'text': 'one two three',
      'claude': <Object?>[],
      'lang': 'pl',
    });
    final ask = _obj(
      await app.call('POST', '$url/ask', {
        'text': 'one two three',
        'from': 0,
        'to': 3,
        'question': 'why?',
      }),
    );
    expect(ask['answer'], startsWith('[pl]'));
    expect(ask['span'], 'one');
    final state = _obj(await app.call('GET', url));
    expect(state['text'], 'one two three');
    final asks = (state['meta']! as Json)['asks']! as List;
    expect((asks.first as Json)['question'], 'why?');
    final prop = _obj(
      await app.call('POST', '$url/propose', {
        'text': 'one two three',
        'from': 0,
        'to': 13,
      }),
    );
    expect(prop, {
      'replacement': 'one 2 three better',
      'from': 0,
      'to': 13,
      'stripped': <Object?>[],
      'dropped': <Object?>[],
      'partial': false,
      'outcome': 'ok',
      'proposal': 1,
    });
    final shout = _obj(
      await app.call('POST', '$url/propose', {
        'text': 'one two three',
        'from': 0,
        'to': 3,
        'instruction': 'shout',
      }),
    );
    expect(shout['replacement'], 'ONE');
    final outside = {'text': 'abc', 'from': 2, 'to': 9};
    expect((await app.call('POST', '$url/propose', outside)).$1, 400);
    final noQuestion = {'text': 'abc', 'from': 0, 'to': 1};
    expect((await app.call('POST', '$url/ask', noQuestion)).$1, 400);
  });

  test('a span that starts inside an emoji does not split it', () async {
    final url = '/api/drafts/${await _draft(app)}';
    const text = '🐈 kot';
    await app.call('PUT', url, {'text': text, 'lang': 'pl'});
    // Offset 1 is between the two halves of the cat: it moves behind it.
    final body = {'text': text, 'from': 1, 'to': 6};
    final ask = _obj(
      await app.call('POST', '$url/ask', {...body, 'question': 'why?'}),
    );
    expect(ask['span'], ' kot');
    expect(ask['from'], 1);
    final prop = _obj(await app.call('POST', '$url/propose', body));
    expect(prop['replacement'], ' kot rewritten');
  });

  test('a failing Claude is 502 and the text stays', () async {
    final url = '/api/drafts/${await _draft(app)}';
    await app.call('PUT', url, {'text': 'keep', 'claude': <Object?>[]});
    final failed = await app.call('POST', '$url/propose', {
      'text': 'keep',
      'from': 0,
      'to': 4,
      'instruction': '[fail]',
    });
    expect(failed.$1, 502);
    expect(_obj(failed)['error'], 'claude');
    expect((await app.call('POST', '$url/brief', {'brief': '[fail]'})).$1, 502);
    expect(_obj(await app.call('GET', url))['text'], 'keep');
  });

  test('a client that hangs up is not an error', () async {
    for (final request in [
      'GET /version HTTP/1.1\r\nHost: 127.0.0.1:${app.port}\r\n\r\n',
      // A body cut short.
      [
        'POST /api/drafts HTTP/1.1',
        'Host: 127.0.0.1:${app.port}',
        'Content-Length: 50',
        '',
        '{',
      ].join('\r\n'),
      'garbage\r\n\r\n',
    ]) {
      final socket = await Socket.connect('127.0.0.1', app.port);
      socket.write(request);
      await socket.flush();
      socket.destroy();
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect((await app.call('GET', '/version')).$1, 200);
  });

  test('validation and odd routes', () async {
    final url = '/api/drafts/${await _draft(app)}';
    final cases = <(String, String, Object?, int)>[
      (
        'POST',
        '$url/ask',
        {'text': 1, 'from': 0, 'to': 0, 'question': 'q'},
        400,
      ),
      ('POST', '$url/brief', {'brief': '  '}, 400),
      (
        'POST',
        '$url/propose',
        {'text': 'ab', 'from': 0, 'to': 1, 'instruction': 5},
        400,
      ),
      (
        'POST',
        '$url/propose',
        {'text': 'ab', 'from': 0, 'to': 1, 'previous': null},
        400,
      ),
      (
        'POST',
        '$url/propose',
        {
          'text': 'ab',
          'from': 0,
          'to': 1,
          'revises': [true],
        },
        400,
      ),
      ('POST', '$url/ask', [1], 400),
      ('PUT', url, [1], 400),
      ('POST', '$url/nothing', <String, Object?>{}, 404),
      ('PUT', '/api/drafts', <String, Object?>{}, 404),
      ('POST', '/version', <String, Object?>{}, 404),
      ('POST', url, <String, Object?>{}, 404),
      ('GET', '$url/ask', null, 404),
    ];
    for (final (method, path, body, status) in cases) {
      final answer = await app.call(method, path, body);
      expect(answer.$1, status, reason: '$method $path $body');
    }
    expect((await app.call('PATCH', url)).$1, 501);
  });

  test('fewer answers than questions', () async {
    final url = '/api/drafts/${await _draft(app)}';
    await app.call('POST', '$url/brief', {'brief': 'x'});
    final r = _obj(
      await app.call('POST', '$url/intake', {
        'answers': ['only one'],
      }),
    );
    expect(r['questions'], isEmpty);
    final meta = (r['state']! as Json)['meta']! as Json;
    expect(
      [for (final i in meta['intake']! as List) (i as Json)['a']],
      ['only one', ''],
    );
  });

  test('without a job store there is nothing to resume', () async {
    expect(app.server.resumeJobs(), isEmpty);
    expect(_obj(await app.call('GET', '/api/busy')), {
      'busy': false,
      'jobs': <Object?>[],
      'failed': <Object?>[],
    });
    final retry = await app.call('POST', '/api/jobs/x/retry', {});
    expect(retry.$1, 404);
    expect(_obj(retry), {'error': 'not-found'});
  });
}
