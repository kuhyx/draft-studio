/// Shared pieces for the Gmail tests: sample mails and fake `claude -p`
/// transcripts.
library;

import 'dart:convert';
import 'dart:io';

import 'package:draft_studio_server/src/gmail.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/mail.dart';
import 'package:draft_studio_server/src/transcript.dart';

/// The connector's tool prefix.
const prefix = 'mcp__claude_ai_Gmail__';

/// One inline image.
final Json att = {
  'content': 'sha256:${'a' * 64}:/d/assets/p.png',
  'filename': 'p.png',
  'mimeType': 'image/png',
  'inline': true,
};

/// A mail without files.
const plain = Mail(to: ['a@b.c'], subject: 'S', text: 'B', html: '<p>B</p>');

/// A mail with one file.
final pics = Mail(
  to: ['a@b.c'],
  subject: 'S',
  text: 'B',
  html: '<p><img src="cid:att0" alt=""></p>',
  attachments: [att],
);

/// One tool call of a fake transcript.
Call call(
  String name, [
  Json input = const {},
  String? result = '',
  bool error = false,
]) => (name: name, input: input, result: result, error: error);

/// A `create_draft` of [mail] that returned [id].
Call create({Mail? mail, String id = 'r1', Json extra = const {}}) => call(
  createDraft,
  {...(mail ?? plain).payload(), ...extra},
  jsonEncode({'id': id, 'threadId': 't'}),
);

/// What `claude -p --output-format json` prints for [calls].
String transcript(List<Call> calls, {Json? result}) => jsonEncode([
  for (final (n, c) in calls.indexed) ...[
    {
      'type': 'assistant',
      'message': {
        'content': [
          {'type': 'tool_use', 'id': 'tu$n', 'name': c.name, 'input': c.input},
        ],
      },
    },
    if (c.result != null)
      {
        'type': 'user',
        'message': {
          'content': [
            {
              'type': 'tool_result',
              'tool_use_id': 'tu$n',
              'content': [
                {'type': 'text', 'text': c.result},
              ],
              'is_error': c.error,
            },
          ],
        },
      },
  ],
  {
    'type': 'assistant',
    'message': {
      'content': [
        {'type': 'text', 'text': 'x'},
      ],
    },
  },
  {
    'type': 'result',
    'is_error': false,
    'structured_output': result ?? {'id': 'r1', 'created': true},
  },
]);

/// A stand-in for the command runner that records what it was asked.
final class Rec {
  /// Prints [out] and exits with [code].
  new(this.out, {this.code = 0});

  /// The output.
  final String out;

  /// The exit code.
  final int code;

  /// The last command; empty when none ran.
  List<String> argv = [];

  /// Its time limit.
  Duration? timeout;

  /// Its working folder.
  String? cwd;

  /// Its environment.
  Map<String, String>? env;

  /// The runner.
  Future<ProcessResult> run(
    List<String> argv, {
    Duration? timeout,
    String? workingDirectory,
    Map<String, String>? env,
  }) async {
    this.argv = argv;
    this.timeout = timeout;
    cwd = workingDirectory;
    this.env = env;
    return ProcessResult(1, code, out, 'err');
  }

  /// The argument after [flag].
  String after(String flag) => argv[argv.indexOf(flag) + 1];
}

/// One upsert against a run that printed [out].
Future<(Json, Rec)> upsert(
  String out, {
  Mail mail = plain,
  String gid = '',
  int code = 0,
}) async {
  final rec = Rec(out, code: code);
  final cli = CliGmail(binary: '/bin/claude', run: rec.run);
  return (await cli.upsert(mail, gid, 'studio1'), rec);
}
