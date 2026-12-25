/// Transcript checks: every way a `claude -p` Gmail run can differ from its
/// claim is refused.
library;

import 'dart:convert';

import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/mail.dart';
import 'package:draft_studio_server/src/transcript.dart';
import 'package:test/test.dart';

import 'support/gmail_fixtures.dart';
import 'support/temp.dart';

typedef _Case = (List<Call>, Json?, Mail, String);

const Json _new = {'id': 'new', 'created': true};
const Json _old = {'id': 'r1', 'created': false};

Call _get(String id) => call(getDraft, {'draftId': id});

Call _delete(String id) => call(deleteDraft, {'draftId': id});

Call _update(String draftId, String reply, {Mail? mail, bool error = false}) =>
    call(
      updateDraft,
      {'draftId': draftId, ...(mail ?? plain).payload()},
      reply,
      error,
    );

Call _wrote(Json input, [String? reply = '{"id": "r1"}', bool error = false]) =>
    call(createDraft, input, reply, error);

List<_Case> _cases() {
  final refused = _wrote(pics.payload(), "files can't be attached");
  final picsNew = create(mail: pics, id: 'new');
  return [
    ([call('${prefix}send_message')], null, plain, ''),
    ([create()], {'id': 1, 'created': true}, plain, ''),
    ([create()], {'id': 'r1', 'created': 'yes'}, plain, ''),
    ([], null, plain, ''),
    ([create(), create(id: 'r2')], null, plain, ''), // two drafts
    // The connector refuses in a plain (non-error) result; the claimed id is
    // not in it.
    ([refused], {'id': '', 'created': false}, pics, ''),
    ([refused], {'id': '', 'created': true}, pics, ''),
    ([_get('r1'), _update('r1', 'refused')], _old, plain, 'r1'),
    (
      [
        _wrote({...plain.payload(), 'body': 'B, reworded'}),
      ],
      null,
      plain,
      '',
    ),
    (
      [
        _wrote({...plain.payload(), 'htmlBody': '<p>x</p>'}),
      ],
      null,
      plain,
      '',
    ),
    (
      [
        create(extra: const {'includeSignature': true}),
      ],
      null,
      plain,
      '',
    ),
    ([_wrote(pics.payload()..remove('attachments'))], null, pics, ''),
    ([_wrote(plain.payload(), 'quota', true)], null, plain, ''),
    // The claimed id is not the one create_draft returned.
    ([create(id: 'zzz')], null, plain, ''),
    ([_wrote(plain.payload(), null)], null, plain, ''), // no tool result
    ([create(), _delete('x')], null, plain, ''), // delete outside a replace
    (
      [_get('r1'), _update('r1', '{"id": "r1"}')],
      {'id': 'r1', 'created': true},
      plain,
      'r1',
    ),
    ([_get('r1'), create()], _old, plain, 'r1'),
    (
      [_get('r1'), _update('other', '{"id": "other"}')],
      {'id': 'other', 'created': false},
      plain,
      'r1',
    ),
    ([_get('r1'), _update('other', '{"id": "other"}')], _old, plain, 'r1'),
    ([_get('r1'), _update('r1', 'x', error: true)], _old, plain, 'r1'),
    // Updated the stored draft but claims another id.
    (
      [_get('r1'), _update('r1', '{"id": "zz"}')],
      {'id': 'zz', 'created': false},
      plain,
      'r1',
    ),
    // Created without checking the stored one.
    ([create(id: 'new')], _new, plain, 'r1'),
    ([_get('zz'), create(id: 'new')], _new, plain, 'r1'), // checked another id
    ([_delete('old'), picsNew], _new, pics, 'old'), // delete before create
    ([picsNew, _delete('other')], _new, pics, 'old'),
    ([picsNew], _new, pics, 'old'), // old one left behind
    ([picsNew, _delete('old'), _delete('old')], _new, pics, 'old'),
    (
      [_update('old', '{"id": "old"}', mail: pics)],
      {'id': 'old', 'created': false},
      pics,
      'old',
    ),
    (
      [create(mail: pics, id: 'old'), _delete('old')],
      {'id': 'old', 'created': true},
      pics,
      'old',
    ),
  ];
}

void main() {
  setUp(ownEnvironment);

  for (final (i, (calls, result, mail, gid)) in _cases().indexed) {
    test('rejects case $i', () async {
      await expectLater(
        upsert(
          transcript(calls, result: result),
          mail: mail,
          gid: gid,
        ),
        throwsA(isA<GmailError>()),
      );
    });
  }

  test('an is_error that Python takes as true is an error', () {
    for (final (flag, error) in <(Object?, bool)>[
      (1, true),
      ('true', true),
      (null, false),
      (0, false),
      ('', false),
      (<Object?>[], false),
    ]) {
      final printed = transcript([call(createDraft)])
          .replaceFirst('"is_error":false', '"is_error":${jsonEncode(flag)}');
      expect(calls(printed).single.error, error, reason: '$flag');
    }
  });

  test('refuses transcripts of another shape', () {
    Json wrap(Json block) => {
      'message': {
        'content': [block],
      },
    };
    for (final bad in [
      <String, Object?>{},
      [
        wrap({'type': 'tool_use'}),
      ],
      [
        wrap({'type': 'tool_use', 'name': 'x', 'input': 'y'}),
      ],
    ]) {
      expect(() => calls(jsonEncode(bad)), throwsFormatException);
    }
    final found = calls(
      jsonEncode([
        wrap({'type': 'tool_use', 'id': 'a', 'name': 'x'}),
        wrap({'type': 'tool_result', 'tool_use_id': 'a', 'content': 5}),
        3,
      ]),
    );
    expect(found.single.result, '');
    expect(found.single.input, isEmpty);
  });
}
