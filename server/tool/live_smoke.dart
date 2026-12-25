/// Live smoke run: one throwaway brief through a real headless `claude -p`.
///
/// Checks intake questions, a first draft, an "ask" answer and a rewrite come
/// back, then probes (read-only: list_drafts) whether a headless `claude -p`
/// can reach the claude.ai Gmail connector. Creates no Gmail draft.
///
/// Usage: `dart run tool/live_smoke.dart [--skip-gmail]`
/// Exit: 0 all passed, 1 a step failed. Prints one JSON report.
library;

import 'dart:convert';
import 'dart:io';

import 'package:draft_studio_server/src/claude.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/subprocess.dart';
import 'package:draft_studio_server/src/transcript.dart';

const _brief =
    'A two-sentence note to a neighbour asking them to water my plants while '
    'I am away for a week.';
const _listDrafts = 'mcp__claude_ai_Gmail__list_drafts';

/// Can headless claude -p call the Gmail connector? Read-only list_drafts.
Future<Json> _gmailProbe(String binary) async {
  var used = <String>[];
  var ok = false;
  try {
    final done = await runProcess(
      [
        binary,
        '-p',
        [
          'Call the Gmail list_drafts tool once with maxResults 1.',
          'Reply with only the number of drafts.',
        ].join(' '),
        '--model',
        'sonnet',
        '--restricted',
        '--setting-sources',
        '',
        '--no-session-persistence',
        '--allowedTools',
        _listDrafts,
        '--disallowedTools',
        [
          'mcp__claude_ai_Gmail__send_message',
          'mcp__claude_ai_Gmail__create_draft',
          'WebSearch',
          'WebFetch',
        ].join(','),
        '--output-format',
        'json',
      ],
      timeout: const Duration(seconds: 180),
      workingDirectory: '/tmp',
    );
    used = [for (final call in calls('${done.stdout}')) call.name];
    ok = done.exitCode == 0 && used.contains(_listDrafts);
  } on Exception catch (e) {
    stderr.writeln('gmail probe: $e');
  }
  return {
    'connector_reachable': ok,
    'tools_used': used,
    'path': ok ? 'b: claude -p + Gmail connector' : 'a: OAuth token',
  };
}

Future<void> _steps(Claude claude, Json report) async {
  final watch = Stopwatch()..start();
  const first = Context(
    kind: 'text',
    lang: '',
    brief: _brief,
    intake: [],
    text: '',
  );
  final intake = await claude.intake(first);
  report['intake'] = intake;
  final lang = intake['lang']! as String;
  final answers = <Json>[
    for (final q in intake['questions']! as List)
      {
        'q': q,
        'a': 'Keep it friendly; I leave on Monday; the key is under the mat.',
      },
  ];
  final drafted = await claude.draft(
    Context(kind: 'text', lang: lang, brief: _brief, intake: answers, text: ''),
  );
  final text = drafted['text']! as String;
  report['draft'] = text;
  final dot = text.indexOf('.') + 1;
  Context span(String instruction) => Context(
    kind: 'text',
    lang: lang,
    brief: _brief,
    intake: answers,
    text: text,
    sel: (0, dot == 0 ? text.length : dot),
    instruction: instruction,
  );
  report['ask'] = await claude.ask(span('Is this sentence polite enough?'));
  report['rewrite'] = await claude.rewrite(span('Make it shorter.'));
  report['claude_seconds'] = (watch.elapsedMilliseconds / 100).round() / 10;
}

bool _filled(Object? value) => switch (value) {
  null || '' => false,
  final Json json => json.isNotEmpty,
  _ => true,
};

Future<void> main(List<String> argv) async {
  if (argv.any((a) => a != '--skip-gmail')) {
    stderr.writeln('usage: live_smoke [--skip-gmail]');
    exit(2);
  }
  final binary = claudeBinary();
  final report = <String, Object?>{'binary': binary};
  try {
    await _steps(CliClaude(binary: binary), report);
  } on ClaudeError catch (e) {
    report['error'] = '$e';
  }
  if (argv.isEmpty) report['gmail'] = await _gmailProbe(binary);
  stdout.writeln(const JsonEncoder.withIndent(' ').convert(report));
  var ok =
      !report.containsKey('error') &&
      ['draft', 'ask', 'rewrite'].every((k) => _filled(report[k]));
  if (report['gmail'] case final Json gmail) {
    ok = ok && gmail['connector_reachable'] == true;
  }
  exit(ok ? 0 : 1);
}
