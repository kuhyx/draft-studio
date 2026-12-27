/// The one Claude interface and the headless `claude -p` behind it (the fake:
/// `claude_fake.dart`).
///
/// Every call sends the whole context: brief, intake answers, the current
/// draft with the selected span marked, and kuhy's instruction. It runs on
/// kuhy's subscription (`claude -p`, OAuth), never on the API, and never with
/// `--bare` (that mode only accepts an API key). Hooks, CLAUDE.md, tools and
/// MCP servers are all off, so a call is text in, JSON out.
library;

import 'dart:convert';
import 'dart:io';

import 'package:draft_studio_server/src/env.dart';
import 'package:draft_studio_server/src/errors.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/promptbase.dart';
import 'package:draft_studio_server/src/prompts.dart';
import 'package:draft_studio_server/src/subprocess.dart';
import 'package:path/path.dart' as p;

export 'package:draft_studio_server/src/promptbase.dart';

/// Every `claude -p` names its permission mode: `--setting-sources ""` cannot
/// switch off managed settings, and a managed `bypassPermissions` makes
/// `--restricted` exit 1 before answering (2026-12-18: every rewrite failed).
/// `dontAsk` runs only pre-approved tools and denies the rest.
const permissionArgs = ['--permission-mode', 'dontAsk'];

/// Claude could not answer (CLI missing, failed, timed out, bad output).
class ClaudeError extends RuntimeError {
  /// Claude failed because of [message].
  const new([super.message]);
}

/// The five things the editor asks of Claude.
abstract interface class Claude {
  /// `{"lang", "questions"}`; no questions means ready to draft.
  Future<Json> intake(Context ctx);

  /// `{"text", "subject", "captures"}` of the first draft.
  Future<Json> draft(Context ctx);

  /// The answer to a question about the marked span; never changes the draft.
  Future<String> ask(Context ctx);

  /// `{"replacement", "captures"}` for the marked span.
  Future<Json> rewrite(Context ctx);

  /// [capture] corrected after the browser found no unique element ([error]
  /// carries `seen`).
  Future<Json> fixCapture(Context ctx, Json capture, Json error);
}

/// Where the `claude` command is: `$DRAFT_STUDIO_CLAUDE_BIN`, or the user's.
String claudeBinary() =>
    getenv('DRAFT_STUDIO_CLAUDE_BIN') ??
    p.join(getenv('HOME')!, '.local/bin/claude');

/// Headless `claude -p` on kuhy's subscription.
final class CliClaude implements Claude {
  /// Runs [binary] with [model], at most [timeout] per call.
  const new({
    required this.binary,
    this.model = 'sonnet',
    this.timeout = const Duration(seconds: 300),
    this.run = runProcess,
  });

  /// The `claude` command.
  final String binary;

  /// The model's name.
  final String model;

  /// How long one call may take.
  final Duration timeout;

  /// Runs the command.
  final Run run;

  Future<Json> _run(String task, Context ctx, Json schema) async {
    final argv = [
      binary,
      '-p',
      'Task: $task\n\n${ctx.render()}',
      '--model',
      model,
      '--restricted',
      ...permissionArgs,
      '--tools',
      '',
      '--strict-mcp-config',
      '--setting-sources',
      '',
      '--no-session-persistence',
      '--system-prompt',
      systemPrompt,
      '--output-format',
      'json',
      '--json-schema',
      encode(schema),
    ];
    return parseResult(
      await claudeOutput(
        () => run(argv, timeout: timeout, workingDirectory: '/tmp'),
        ClaudeError.new,
      ),
    );
  }

  @override
  Future<Json> intake(Context ctx) async {
    final out = await _run(intakeTask, ctx, intakeSchema);
    return {'lang': _string(out, 'lang'), 'questions': _questions(out)};
  }

  @override
  Future<Json> draft(Context ctx) async {
    final out = await _run(draftTask, ctx, draftSchema);
    return {
      'text': _string(out, 'text'),
      'subject': _string(out, 'subject'),
      'captures': _captures(out),
    };
  }

  @override
  Future<String> ask(Context ctx) async =>
      _string(await _run(askTask, ctx, askSchema), 'answer');

  @override
  Future<Json> rewrite(Context ctx) async {
    final out = await _run(rewriteTask(ctx), ctx, rewriteSchema);
    return {
      'replacement': _string(out, 'replacement'),
      'captures': _captures(out),
    };
  }

  @override
  Future<Json> fixCapture(Context ctx, Json capture, Json error) async =>
      switch (await _run(fixTask(capture, error), ctx, fixSchema)) {
        {'capture': final Json fixed} => fixed,
        _ => throw const ClaudeError('missing capture'),
      };
}

/// What a `claude -p` run printed; [fail] makes the error when it did not run
/// or exited with one.
Future<String> claudeOutput(
  Future<ProcessResult> Function() run,
  Exception Function(String) fail,
) async {
  final ProcessResult done;
  try {
    done = await run();
  } on Exception catch (e) {
    throw fail('claude did not run: $e');
  }
  if (done.exitCode != 0) {
    throw fail('claude exited ${done.exitCode}: ${errorTail(done, 500)}');
  }
  return '${done.stdout}';
}

String _string(Json out, String key) => switch (out[key]) {
  final String text => text,
  _ => throw ClaudeError('missing string $key'),
};

List<String> _questions(Json out) => switch (out['questions']) {
  final List<Object?> all when all.every((q) => q is String) => all.cast(),
  _ => throw const ClaudeError('questions must be a list of strings'),
};

/// The requested screenshots; `shots.dart` checks each and drops a bad one.
List<Object?> _captures(Json out) => switch (out['captures'] ?? const []) {
  final List<Object?> all => all,
  _ => throw const ClaudeError('captures must be a list'),
};

/// The structured output in what `claude -p --output-format json` printed.
Json parseResult(String stdout) {
  final Object? messages;
  try {
    messages = jsonDecode(stdout);
  } on FormatException {
    throw const ClaudeError('claude output is not JSON');
  }
  if (messages is! List) {
    throw const ClaudeError('claude output is not a message list');
  }
  final last = messages
      .whereType<Json>()
      .where((message) => message['type'] == 'result')
      .lastOrNull;
  return switch (last) {
    null => throw const ClaudeError('claude returned no result'),
    _ when truthy(last['is_error']) => throw ClaudeError(
      'claude error: ${last['result']}',
    ),
    {'structured_output': final Json out} => out,
    _ => throw const ClaudeError('claude returned no structured output'),
  };
}
