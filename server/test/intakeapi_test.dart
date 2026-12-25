/// The brief and intake rounds, over the whole server.
library;

import 'package:draft_studio_server/src/claude.dart';
import 'package:draft_studio_server/src/claude_fake.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:test/test.dart';

import 'support/app.dart';

/// Never satisfied: asks another round every time.
final class _Asking extends FakeClaude {
  @override
  Future<Json> intake(Context ctx) async => {
    'lang': 'en',
    'questions': ['again?'],
  };
}

Future<String> _draft(App app, [String kind = 'text']) async {
  final (_, made) = await app.call('POST', '/api/drafts', {'kind': kind});
  return (made! as Map)['id'] as String;
}

Future<Map<String, Object?>> _post(App app, String path, Object body) async {
  final (status, out) = await app.call('POST', '/api/drafts/$path', body);
  expect(status, 200, reason: '$out');
  return out! as Map<String, Object?>;
}

Map<String, Object?> _state(Map<String, Object?> reply) =>
    reply['state']! as Map<String, Object?>;

Map<String, Object?> _meta(Map<String, Object?> reply) =>
    _state(reply)['meta']! as Map<String, Object?>;

void main() {
  test('rounds of questions, then the draft', () async {
    final app = await startApp();
    final id = await _draft(app, 'mail');
    final r1 = await _post(app, '$id/brief', {
      'brief': 'Napisz maila [2rounds]',
    });
    expect(r1['questions'], isNotEmpty);
    expect(_meta(r1)['lang'], 'pl');
    final r2 = await _post(app, '$id/intake', {
      'answers': ['Ania', 'ciepło'],
    });
    expect(r2['questions'], hasLength(1));
    final r3 = await _post(app, '$id/intake', {
      'answers': ['piątek'],
    });
    expect(r3['questions'], isEmpty);
    final text = _state(r3)['text']! as String;
    expect(text, contains('Ania'));
    expect(_state(r3)['claude'], [
      [0, text.length],
    ]);
    expect(_meta(r3)['subject'], startsWith('[pl]'));
    expect(_meta(r3)['phase'], 'editing');
    final (status, _) = await app.call('POST', '/api/drafts/$id/intake', {
      'answers': [1],
    });
    expect(status, 400);
  });

  test('your subject is kept', () async {
    final app = await startApp();
    final id = await _draft(app, 'mail');
    await app.call('PUT', '/api/drafts/$id', {
      'subject': 'Mine',
      'subjectAuthor': 'you',
    });
    final reply = await _post(app, '$id/brief', {'brief': 'hello [noq]'});
    expect(_meta(reply)['subject'], 'Mine');
    expect(_state(reply)['text'], startsWith('Draft for'));
  });

  test('the rounds are capped', () async {
    final app = await startApp(claude: _Asking());
    final id = await _draft(app);
    var reply = await _post(app, '$id/brief', {'brief': 'x'});
    for (var i = 0; i < 10 && (reply['questions']! as List).isNotEmpty; i++) {
      reply = await _post(app, '$id/intake', {
        'answers': ['a'],
      });
    }
    expect(reply['questions'], isEmpty);
    expect(_state(reply)['text'], isNotEmpty);
  });

  test('fewer answers than questions leave the rest empty', () async {
    final app = await startApp();
    final id = await _draft(app);
    await _post(app, '$id/brief', {'brief': 'x'});
    final reply = await _post(app, '$id/intake', {
      'answers': ['only one'],
    });
    expect(reply['questions'], isEmpty);
    expect(
      [for (final item in _meta(reply)['intake']! as List) (item as Map)['a']],
      ['only one', ''],
    );
  });

  test('a bad brief or bad answers are refused', () async {
    final app = await startApp();
    final id = await _draft(app);
    for (final body in <Object>[
      {'brief': '  '},
      {'brief': 3},
      <String, Object?>{},
    ]) {
      final (status, out) = await app.call(
        'POST',
        '/api/drafts/$id/brief',
        body,
      );
      expect((status, '$out'), (400, '{error: bad-brief}'), reason: '$body');
    }
    for (final body in <Object>[
      {'answers': 'a'},
      {
        'answers': [1],
      },
      <String, Object?>{},
    ]) {
      final (status, out) = await app.call(
        'POST',
        '/api/drafts/$id/intake',
        body,
      );
      expect((status, '$out'), (400, '{error: bad-answers}'), reason: '$body');
    }
  });

  test('a failing Claude is a 502 and the text stays', () async {
    final app = await startApp();
    final id = await _draft(app);
    await app.call('PUT', '/api/drafts/$id', {
      'text': 'keep',
      'claude': <Object?>[],
    });
    final (status, _) = await app.call('POST', '/api/drafts/$id/brief', {
      'brief': '[fail]',
    });
    expect(status, 502);
    final (_, state) = await app.call('GET', '/api/drafts/$id');
    expect((state! as Map)['text'], 'keep');
  });
}
