/// Claude's made-up image links never reach kuhy: stripped, the rest of the
/// answer kept (`tests/test_invented_images.py`, the route side).
library;

import 'package:draft_studio_server/src/claude.dart';
import 'package:draft_studio_server/src/claude_fake.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/log.dart';
import 'package:test/test.dart';

import 'support/app.dart';
import 'support/imgdata.dart';

const _fakeLink = '![](assets/$fakeImage)';

/// Rewrites with a fixed [replacement] and keeps what it was asked.
final class _Fixed implements Claude {
  _Fixed(this.replacement);

  final String replacement;
  final seen = <Context>[];

  @override
  Future<Json> rewrite(Context ctx) async {
    seen.add(ctx);
    return {'replacement': replacement, 'captures': <Object?>[]};
  }

  @override
  Never noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

Future<String> _make(App app) async {
  final (_, made) = await app.call('POST', '/api/drafts', {'kind': 'text'});
  return (made! as Json)['id']! as String;
}

Future<String> _draft(App app, String text) async {
  final id = await _make(app);
  await app.call('PUT', '/api/drafts/$id', {
    'text': text,
    'claude': <Object?>[],
    'phase': 'editing',
  });
  return id;
}

Future<Answer> _propose(
  App app,
  String id,
  String text, [
  String instruction = '',
]) => app.call('POST', '/api/drafts/$id/propose', {
  'text': text,
  'from': 0,
  'to': text.length,
  'instruction': instruction,
});

List<Json> _events(App app, String id, String type) => [
  for (final entry in app.store.history(id).cast<Json>())
    if (entry['type'] == type) entry,
];

void main() {
  test('an invented image is stripped, logged, and the text kept', () async {
    final warned = <String>[];
    final listening = log.onRecord.listen((r) => warned.add(r.message));
    addTearDown(listening.cancel);
    final app = await startApp();
    final id = await _draft(app, 'one two three');
    final (status, out) = await _propose(app, id, 'one two three', '[fakeimg]');
    expect(status, 200);
    expect(out, {
      'replacement': 'one two three rewritten',
      'from': 0,
      'to': 13,
      'stripped': [_fakeLink],
      'dropped': <Object?>[],
      'partial': false,
      'outcome': 'ok',
      'proposal': 1,
    });
    expect(warned.join('\n'), contains(fakeImage));
    final logged = _events(app, id, 'proposal').single;
    expect(logged['replacement'], 'one two three rewritten');
    expect(logged['stripped'], [_fakeLink]);
    expect(app.store.get(id)['text'], 'one two three');
  });

  test('a proposal keeping a stored image passes', () async {
    final app = await startApp();
    final id = await _draft(app, '');
    final name = app.store.addAsset(id, 'panel.png', png());
    final text = 'Look ![](assets/$name) here';
    final (status, out) = await _propose(app, id, text, 'lang');
    expect(status, 200);
    expect((out! as Json)['replacement'], endsWith(text));
    expect((out as Json)['stripped'], isEmpty);
    expect(_events(app, id, 'proposal').single['stripped'], isEmpty);
  });

  test("kuhy's own images in the span survive", () async {
    final app = await startApp();
    const text = 'Me ![](https://kuhy.pl/me.png) and ![](assets/typed.png)';
    final id = await _draft(app, text);
    final (status, out) = await _propose(app, id, text, 'lang');
    expect(status, 200);
    expect((out! as Json)['replacement'], endsWith('] $text'));
    expect((out as Json)['stripped'], isEmpty);
  });

  test('a first draft with an invented image keeps the text', () async {
    final app = await startApp();
    final id = await _make(app);
    final (status, out) = await app.call('POST', '/api/drafts/$id/brief', {
      'brief': 'note [noq] [fakeimg]',
    });
    final step = out! as Json;
    expect(status, 200);
    expect(step['stripped'], [_fakeLink]);
    final text = app.store.get(id)['text']! as String;
    expect(text, 'Draft for note [noq] [fakeimg].\n\n\n\nBest regards');
    expect((step['state']! as Json)['claude'], [
      [0, text.length],
    ]);
    expect(_events(app, id, 'stripped').single['stripped'], [_fakeLink]);
  });

  test('a first draft keeps an image kuhy put in the brief', () async {
    final app = await startApp();
    final id = await _make(app);
    final (status, out) = await app.call('POST', '/api/drafts/$id/brief', {
      'brief': 'note [noq] [fakeimg] $_fakeLink',
    });
    expect(status, 200);
    expect((out! as Json)['stripped'], isEmpty);
    expect(app.store.get(id)['text'], endsWith(_fakeLink));
    expect(_events(app, id, 'stripped'), isEmpty);
  });

  test('intake questions carry an empty stripped list', () async {
    final app = await startApp();
    final id = await _make(app);
    final (status, out) = await app.call('POST', '/api/drafts/$id/brief', {
      'brief': 'note',
    });
    expect(status, 200);
    expect((out! as Json)['questions'], isNotEmpty);
    expect((out as Json)['stripped'], isEmpty);
  });

  test('an invented link that cannot be cut drops the answer', () async {
    final app = await startApp(claude: _Fixed('A ![a](x.png unclosed'));
    final id = await _draft(app, 'abc');
    final (status, out) = await _propose(app, id, 'abc');
    expect(
      [status, out],
      [
        502,
        {'error': 'claude'},
      ],
    );
    expect(_events(app, id, 'proposal'), isEmpty);
  });

  test('Claude is told the stored asset names', () async {
    final claude = _Fixed('x');
    final app = await startApp(claude: claude);
    final id = await _draft(app, '');
    final b = app.store.addAsset(id, 'b.png', png(width: 5, height: 5));
    final a = app.store.addAsset(id, 'a.png', png(width: 6, height: 6));
    expect((await _propose(app, id, 'abc')).$1, 200);
    expect(claude.seen.single.assets, [a, b]..sort());
  });

  test('save keeps a missing link but approve refuses it', () async {
    final app = await startApp();
    const text = 'Hi\n![](assets/TODO-cyberfolks-01-panel.png)\n';
    final id = await _draft(app, text);
    expect(app.store.get(id)['text'], text);
    final (status, out) = await app.call('POST', '/api/drafts/$id/approve', {
      'text': text,
    });
    expect(
      [status, out],
      [
        409,
        {'error': 'missing-asset'},
      ],
    );
    expect((app.store.get(id)['meta']! as Json)['phase'], 'editing');
  });
}
