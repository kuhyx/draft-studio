/// CliGmail: argv, env and prompt of the headless `claude -p`, update and
/// replace flows.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:draft_studio_server/src/env.dart';
import 'package:draft_studio_server/src/gmail.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/mail.dart';
import 'package:draft_studio_server/src/transcript.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/gmail_fixtures.dart';
import 'support/temp.dart';

final Matcher _gmailError = throwsA(isA<GmailError>());

void main() {
  setUp(ownEnvironment);

  test('reads string tool results', () async {
    final messages = jsonDecode(transcript([create()])) as List;
    for (final message in messages.cast<Json>()) {
      if (message case {'message': {'content': final List<Object?> blocks}}) {
        for (final block in blocks.cast<Json>()) {
          if (block['type'] == 'tool_result') {
            block['content'] = '{"id": "r1"}';
          }
        }
      }
    }
    messages.insert(0, {
      'type': 'user',
      'message': {'content': 'the prompt'},
    });
    final (out, _) = await upsert(jsonEncode(messages));
    expect(out, {'id': 'r1', 'created': true});
  });

  test('argv, env and prompt', () async {
    final data = p.join(tempDir(), 'x');
    environment['DRAFT_STUDIO_DATA'] = data;
    final (out, rec) = await upsert(
      transcript([call('ToolSearch'), create(), call('StructuredOutput')]),
    );
    expect(out, {'id': 'r1', 'created': true});
    final allowed = rec.after('--allowedTools').split(',');
    expect(allowed.toSet(), allowedTools.toSet());
    expect(allowed, isNot(contains(deleteDraft)));
    expect(allowed.where(RegExp('send|forward|reply').hasMatch), isEmpty);
    final denied = rec.after('--disallowedTools').split(',');
    expect(
      denied,
      containsAll([
        '${prefix}send_message',
        deleteDraft,
        'Glob',
        'Bash',
        'Write',
        'Edit',
      ]),
    );
    for (final flag in ['--add-dir', '--strict-mcp-config', '--bare']) {
      expect(rec.argv, isNot(contains(flag)));
    }
    expect(rec.after('--permission-mode'), 'dontAsk');
    expect(rec.after('-p'), contains(encode(plain.payload())));
    expect(rec.after('-p').toLowerCase(), contains('never send'));
    expect(rec.env!['DRAFT_STUDIO_DRAFT_ID'], 'studio1');
    expect(rec.env!['DRAFT_STUDIO_DATA'], data);
    expect(rec.env!['PATH'], environment['PATH']);
    expect(rec.timeout, const Duration(seconds: 300));
    // cwd is a folder under the data dir (created), never /tmp (tmpfs).
    expect(rec.cwd, p.join(data, 'gmail-cwd'));
    expect(Directory(rec.cwd!).existsSync(), isTrue);
  });

  test('updates and recreates', () async {
    final updated = transcript(
      [
        call(getDraft, {'draftId': 'r9'}, '{}'),
        call(updateDraft, {
          'draftId': 'r9',
          ...plain.payload(),
        }, '{"id": "r9"}'),
      ],
      result: {'id': 'r9', 'created': false},
    );
    final (out, rec) = await upsert(updated, gid: 'r9');
    expect(out, {'id': 'r9', 'created': false});
    expect(rec.after('-p'), contains('r9'));
    final gone = transcript(
      [
        call(getDraft, {'draftId': 'gone'}, 'not found', true),
        create(id: 'new'),
      ],
      result: {'id': 'new', 'created': true},
    );
    expect((await upsert(gone, gid: 'gone')).$1, {
      'id': 'new',
      'created': true,
    });
  });

  test('replaces a draft with files', () async {
    const result = {'id': 'new', 'created': true};
    String run({required String reply, bool error = false}) => transcript([
      create(mail: pics, id: 'new'),
      call(deleteDraft, {'draftId': 'old'}, reply, error),
    ], result: result);

    final (out, rec) = await upsert(
      run(reply: '{}'),
      mail: pics,
      gid: 'old',
    );
    expect(out, result);
    expect(rec.after('--allowedTools').split(','), contains(deleteDraft));
    final denied = rec.after('--disallowedTools').split(',');
    expect(denied, isNot(contains(deleteDraft)));
    // The connector reads a file reference only from a folder the session may
    // Read.
    expect(rec.after('--add-dir'), '/d/assets');
    expect(denied, isNot(contains('Read')));
    for (final part in ['update_draft', 'delete_draft', '"old"']) {
      expect(rec.after('-p'), contains(part));
    }
    // Already gone in Gmail: the failed delete is fine.
    final gone = run(reply: '404', error: true);
    expect((await upsert(gone, mail: pics, gid: 'old')).$1['id'], 'new');
    // First press of a mail with files: a plain create, no delete allowed.
    final (_, first) = await upsert(
      transcript([create(mail: pics)]),
      mail: pics,
    );
    expect(first.after('--allowedTools'), isNot(contains(deleteDraft)));
  });

  test('process failures', () async {
    await expectLater(upsert(transcript([create()]), code: 2), _gmailError);
    await expectLater(upsert('nope'), _gmailError);
    final broken = jsonEncode([
      {
        'type': 'assistant',
        'message': {
          'content': ['x'],
        },
      },
      {'type': 'result', 'structured_output': <String, Object?>{}},
    ]);
    await expectLater(upsert(broken), _gmailError);
    final slow = CliGmail(
      binary: '/bin/claude',
      run: (argv, {timeout, workingDirectory, env}) async =>
          throw TimeoutException('slow'),
    );
    await expectLater(slow.upsert(plain, '', 's1'), _gmailError);
  });

  test('refuses a prompt over the argv limit', () async {
    final huge = Mail(
      to: ['a@b.c'],
      subject: 'S',
      text: 'x' * 70000,
      html: '<p>${'x' * 70000}</p>',
    );
    final rec = Rec(transcript([create(mail: huge)]));
    final cli = CliGmail(binary: '/bin/claude', run: rec.run);
    await expectLater(cli.upsert(huge, '', 's1'), _gmailError);
    expect(rec.argv, isEmpty);
  });
}
