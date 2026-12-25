/// Claude adapter: prompt context, CLI argv and parsing, errors.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:draft_studio_server/src/claude.dart';
import 'package:draft_studio_server/src/env.dart';
import 'package:draft_studio_server/src/errors.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/prompts.dart';
import 'package:test/test.dart';

import 'support/claude_ctx.dart';
import 'support/gmail_fixtures.dart';
import 'support/temp.dart';

String _result(Object? out) => jsonEncode([
  {'type': 'system'},
  {'type': 'result', 'is_error': false, 'structured_output': out},
]);

CliClaude _cli(String out, {int code = 0}) => CliClaude(
  binary: '/bin/claude',
  run: Rec(out, code: code).run,
);

final Matcher _claudeError = throwsA(isA<ClaudeError>());

void main() {
  setUp(ownEnvironment);

  test('markSpan', () {
    expect(markSpan('Hello world', 6, 11), 'Hello [[[SEL]]]world[[[/SEL]]]');
    expect(() => markSpan('abc', 2, 1), throwsA(isA<ValueError>()));
    expect(() => markSpan('abc', 0, 9), throwsA(isA<ValueError>()));
  });

  test('render has everything', () {
    final out = ctx(
      intake: [
        {'q': 'Who?', 'a': 'Bob'},
      ],
      kind: 'mail',
      subject: 'Hi',
      sel: (0, 5),
      instruction: 'shorter',
      previous: 'Howdy',
    ).render();
    for (final part in [
      'A note',
      'Who?',
      'Bob',
      '[[[SEL]]]Hello[[[/SEL]]] world',
      'shorter',
      'mail',
      'Hi',
      'en',
      'Howdy',
    ]) {
      expect(out, contains(part));
    }
    expect(ctx(text: '', lang: '').render(), contains('(none yet)'));
  });

  test('render lists only stored images', () {
    final out = ctx(assets: ['panel-1a2b3c4d5e6f.png', 'logo-0a1b2c3d4e5f.jpg'])
        .render();
    expect(out, contains('assets/panel-1a2b3c4d5e6f.png'));
    expect(out, contains('assets/logo-0a1b2c3d4e5f.jpg'));
    expect(
      ctx().render(),
      contains('Stored images:\n(none: write no image links)'),
    );
    for (final part in [
      'Never invent image links',
      'placeholder',
      'Stored images',
    ]) {
      expect(systemPrompt, contains(part));
    }
  });

  test('intake argv is isolated', () async {
    final rec = Rec(
      _result({
        'lang': 'pl',
        'questions': ['Kto?'],
      }),
    );
    final out = await CliClaude(
      binary: '/bin/claude',
      run: rec.run,
    ).intake(ctx());
    expect(out, {
      'lang': 'pl',
      'questions': ['Kto?'],
    });
    expect(rec.argv.first, '/bin/claude');
    for (final flag in [
      '-p',
      '--restricted',
      '--strict-mcp-config',
      '--no-session-persistence',
      '--json-schema',
    ]) {
      expect(rec.argv, contains(flag));
    }
    expect(rec.after('--tools'), '');
    expect(rec.after('--setting-sources'), '');
    // A managed bypassPermissions makes --restricted exit 1 unless named.
    expect(rec.after('--permission-mode'), 'dontAsk');
    // --bare forces an API key; subscription only.
    expect(rec.argv, isNot(contains('--bare')));
    expect(rec.timeout, const Duration(seconds: 300));
    expect(rec.cwd, '/tmp');
  });

  test('draft, ask and rewrite', () async {
    expect(await _cli(_result({'text': 'Body', 'subject': 'S'})).draft(ctx()), {
      'text': 'Body',
      'subject': 'S',
      'captures': <Object?>[],
    });
    expect(
      await _cli(_result({'answer': 'Because.'}))
          .ask(ctx(sel: (0, 5), instruction: 'why?')),
      'Because.',
    );
    for (final context in [
      ctx(sel: (0, 5)),
      ctx(sel: (0, 5), instruction: 'shorter'),
      ctx(sel: (0, 5), previous: 'Yo'),
    ]) {
      expect(await _cli(_result({'replacement': 'Hi'})).rewrite(context), {
        'replacement': 'Hi',
        'captures': <Object?>[],
      });
    }
  });

  test('captures are passed on', () async {
    final captures = [
      {'key': 'shot-1'},
    ];
    final out = await _cli(_result({'replacement': 'Hi', 'captures': captures}))
        .rewrite(ctx(sel: (0, 5)));
    expect(out['captures'], captures);
  });

  test('fixCapture', () async {
    final fixed = <String, Object?>{'key': 'shot-1'};
    final cli = _cli(_result({'capture': fixed}));
    expect(await cli.fixCapture(ctx(), {}, {}), fixed);
    await expectLater(
      _cli(_result({'no': 1})).fixCapture(ctx(), {}, {}),
      _claudeError,
    );
  });

  test('an is_error that Python takes as true is an error', () {
    String printed(Object? flag) => jsonEncode([
      {
        'type': 'result',
        'is_error': flag,
        'structured_output': <String, Object?>{},
      },
    ]);
    for (final flag in <Object?>[
      1,
      'true',
      'false',
      0.5,
      [0],
      {'a': 0},
    ]) {
      expect(() => parseResult(printed(flag)), _claudeError, reason: '$flag');
    }
    for (final flag in <Object?>[
      null,
      false,
      0,
      0.0,
      '',
      <Object?>[],
      <String, Object?>{},
    ]) {
      expect(parseResult(printed(flag)), isEmpty, reason: '$flag');
    }
  });

  test('refuses bad output', () async {
    for (final (out, code) in [
      ('not json', 0),
      ('[{"type": "result", "is_error": true, "result": "x"}]', 0),
      ('[{"type": "system"}]', 0),
      (_result({'wrong': 1}), 0),
      (_result({'answer': 5}), 0),
      (_result('str'), 0),
      ('{"type": "result"}', 0),
      (_result({'answer': 'x'}), 1),
    ]) {
      await expectLater(
        _cli(out, code: code).ask(ctx(sel: (0, 1), instruction: 'q')),
        _claudeError,
        reason: out,
      );
    }
    await expectLater(
      _cli(
        _result({
          'lang': 'en',
          'questions': [1],
        }),
      ).intake(ctx()),
      _claudeError,
    );
  });

  test('a timeout or a missing binary is a ClaudeError', () async {
    for (final failure in [
      TimeoutException('slow'),
      const ProcessException('/nope', []),
    ]) {
      final cli = CliClaude(
        binary: '/nope',
        run: (argv, {timeout, workingDirectory, env}) async => throw failure,
      );
      await expectLater(cli.ask(ctx(sel: (0, 1))), _claudeError);
    }
  });

  test('claudeBinary', () {
    environment
      ..remove('DRAFT_STUDIO_CLAUDE_BIN')
      ..['HOME'] = '/home/u';
    expect(claudeBinary(), '/home/u/.local/bin/claude');
    environment['DRAFT_STUDIO_CLAUDE_BIN'] = '/x/claude';
    expect(claudeBinary(), '/x/claude');
  });
}
