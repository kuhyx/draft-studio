/// The server with a job store: busy, retry, replay (`tests/test_server_jobs.py`),
/// and the emoji spans of `tests/test_span.py`.
library;

import 'dart:async';

import 'package:draft_studio_server/src/api.dart';
import 'package:draft_studio_server/src/claude.dart';
import 'package:draft_studio_server/src/claude_fake.dart';
import 'package:draft_studio_server/src/errors.dart';
import 'package:draft_studio_server/src/jobs.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:test/test.dart';

import 'support/app.dart';

/// Answers a question only once [release] completes.
final class _Gated implements Claude {
  final release = Completer<void>();
  final _inner = FakeClaude();

  @override
  Future<String> ask(Context ctx) async {
    await release.future;
    return await _inner.ask(ctx);
  }

  @override
  Never noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

const Map<String, Object> _ask = {
  'text': 'one two three four',
  'from': 0,
  'to': 3,
  'question': 'why',
};

Future<String> _draft(App app, String text) async {
  final (_, made) = await app.call('POST', '/api/drafts', {'kind': 'text'});
  final id = (made! as Json)['id']! as String;
  await app.call('PUT', '/api/drafts/$id', {'text': text, 'phase': 'editing'});
  return id;
}

// A job another, now dead, server left running.
void _leave(App app, String op, String draftId, Json body) => unawaited(
  Jobs('${app.root}/data')
      .run(op, draftId, body, () => Completer<void>().future),
);

List<Json> _asks(App app, String id) =>
    ((app.store.get(id)['meta']! as Json)['asks']! as List).cast<Json>();

void main() {
  test('an ask lands with the job id', () async {
    final app = await startApp(jobs: Jobs.new);
    final id = await _draft(app, 'one two three four');
    final (status, out) = await app.call('POST', '/api/drafts/$id/ask', _ask);
    final entry = out! as Json;
    expect([status, entry['answer']], [200, "[en] About 'one': why"]);
    expect(entry['job'], isNotEmpty);
    expect((await app.call('GET', '/api/busy')).$2, {
      'busy': false,
      'jobs': <Object?>[],
      'failed': <Object?>[],
    });
  });

  test('a job left running lands exactly once', () async {
    final app = await startApp(jobs: Jobs.new);
    final id = await _draft(app, 'one two three four');
    _leave(app, 'ask', id, _ask);
    await app.server.resumeJobs().wait;
    final asks = _asks(app, id);
    expect(asks.map((a) => a['answer']), ["[en] About 'one': why"]);
    expect(((await app.call('GET', '/api/busy')).$2! as Json)['jobs'], isEmpty);
  });

  test('a job that landed but never finished does not land twice', () async {
    final app = await startApp(jobs: Jobs.new);
    final id = await _draft(app, 'one two three four');
    final landed = Completer<void>();
    final old = Jobs('${app.root}/data');
    final deps = Deps(
      store: app.store,
      claude: app.server.deps.claude,
      gmail: app.gmail,
      dist: app.server.deps.dist,
      locales: app.server.deps.locales,
      build: app.server.deps.build,
      jobs: old,
    );
    unawaited(
      old.run('ask', id, _ask, () async {
        await Api(deps, app.server.captures).ask(id, _ask);
        landed.complete();
        await Completer<void>().future;
      }),
    );
    await landed.future;
    await app.server.resumeJobs().wait;
    expect(_asks(app, id), hasLength(1));
  });

  test('replay runs the brief and propose ops too', () async {
    final app = await startApp(jobs: Jobs.new);
    final briefed = await _draft(app, 'one two three four');
    final proposed = await _draft(app, 'one two three four');
    _leave(app, 'brief', briefed, {'brief': 'Mail to the owner [noq]'});
    _leave(app, 'propose', proposed, {
      'text': 'one two three four',
      'from': 0,
      'to': 3,
      'instruction': 'shout',
    });
    await app.server.resumeJobs().wait;
    expect((app.store.get(briefed)['meta']! as Json)['phase'], 'editing');
    final pending = app.store.get(proposed)['proposals']! as List;
    expect((pending.single as Json)['replacement'], 'ONE');
  });

  test('a job with an unknown op fails loudly', () async {
    final app = await startApp();
    await expectLater(
      app.server.replay(
        Job(id: 'x', op: 'gmail', draftId: 'd', body: {}, dir: app.root),
      ),
      throwsA(
        isA<ValueError>().having(
          (e) => '${e.message}',
          'message',
          contains('op'),
        ),
      ),
    );
  });

  test('busy names the running work', () async {
    final claude = _Gated();
    final app = await startApp(claude: claude, jobs: Jobs.new);
    final id = await _draft(app, 'one two three four');
    final asked = app.call('POST', '/api/drafts/$id/ask', _ask);
    var busy = <String, Object?>{};
    for (var i = 0; i < 200 && busy['busy'] != true; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      busy = (await app.call('GET', '/api/busy')).$2! as Json;
    }
    final job = (busy['jobs']! as List).single as Json;
    expect([job['op'], job['draftId']], ['ask', id]);
    claude.release.complete();
    expect((await asked).$1, 200);
  });

  test('a failed replay shows in busy and retry runs it again', () async {
    final app = await startApp(jobs: Jobs.new);
    _leave(app, 'ask', 'nodraft', _ask);
    for (final run in app.server.resumeJobs()) {
      await run;
    }
    final (_, busy) = await app.call('GET', '/api/busy');
    final failed = (busy! as Json)['failed']! as List;
    final id = (failed.single as Json)['id']! as String;
    final (status, out) = await app.call('POST', '/api/jobs/$id/retry', {});
    expect(status, 202);
    expect(out, {'retry': true});
    final (missing, _) = await app.call('POST', '/api/jobs/nothing/retry', {});
    expect(missing, 404);
  });

  test('a selection up to the end of a text with an emoji', () async {
    final app = await startApp();
    const text = 'a 🐈 cat';
    final id = await _draft(app, text);
    Future<Answer> ask(int to) => app.call('POST', '/api/drafts/$id/ask', {
      'text': text,
      'from': 0,
      'to': to,
      'question': 'why',
    });
    final (status, out) = await ask(text.length);
    expect([status, (out! as Json)['span']], [200, text]);
    expect((await ask(text.length + 1)).$1, 400);
  });
}
