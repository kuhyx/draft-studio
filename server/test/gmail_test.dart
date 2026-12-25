/// Gmail draft upsert: exact fields, update or replace the stored draft, never
/// send.
library;

import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:draft_studio_server/src/env.dart';
import 'package:draft_studio_server/src/errors.dart';
import 'package:draft_studio_server/src/gmail.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/mail.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/gmail_fixtures.dart';
import 'support/imgdata.dart';
import 'support/temp.dart';

Json _ref(String path) => {
  'content': 'sha256:${sha256.convert(File(path).readAsBytesSync())}:$path',
  'filename': p.basename(path),
  'mimeType': 'image/png',
  'inline': true,
};

void main() {
  late String tmp;
  late FakeGmail g;
  late String pic;

  setUp(() {
    ownEnvironment();
    tmp = tempDir();
    g = FakeGmail(p.join(tmp, 'gmail-fake.json'));
    pic = p.join(tmp, 'p.png');
    File(pic).writeAsBytesSync(png());
  });

  test('fake creates, updates and recreates', () async {
    final first = await g.upsert(plain, '', 's1');
    expect(first['created'], isTrue);
    final id = first['id']! as String;
    const two = Mail(
      to: ['a@b.c'],
      subject: 'Hi 2',
      text: 'Body 2',
      html: '<p>Body 2</p>',
    );
    expect(await g.upsert(two, id, 's1'), {'id': id, 'created': false});
    expect(g.drafts()[id], {
      'to': ['a@b.c'],
      'subject': 'Hi 2',
      'body': 'Body 2',
      'htmlBody': '<p>Body 2</p>',
      'attachments': <Object?>[],
      'studioId': 's1',
    });
    g.delete(id);
    final third = await g.upsert(plain, id, 's1');
    expect(third['created'], isTrue);
    expect(third['id'], isNot(id));
    expect(g.drafts(), hasLength(1));
    expect(g.sent, 0);
  });

  test('fake replaces a draft with files', () async {
    final mail = Mail(
      to: ['a@b.c'],
      subject: 'S',
      text: 'B',
      html: '<img src="cid:att0">',
      attachments: [_ref(pic)],
    );
    final first = await g.upsert(mail, '', 's1');
    final second = await g.upsert(mail, first['id']! as String, 's1');
    expect(second['created'], isTrue);
    expect(second['id'], isNot(first['id']));
    expect(g.drafts().keys, [second['id']]);
    expect(g.drafts()[second['id']]!['attachments'], [_ref(pic)]);
  });

  test('fake checks file references', () async {
    final good = _ref(pic);
    final hash = (good['content']! as String).substring(7, 71);
    for (final content in [
      'sha256:${'0' * 64}:$pic',
      'sha256:$hash:p.png',
      'aGVsbG8=',
      'x' * 100,
      'sha256:${'0' * 64}:$tmp/gone.png',
    ]) {
      final mail = Mail(
        to: [],
        subject: '',
        text: 't',
        html: '',
        attachments: [
          {...good, 'content': content},
        ],
      );
      await expectLater(g.upsert(mail, '', 's1'), throwsA(isA<GmailError>()));
    }
    expect(g.drafts(), isEmpty);
  });

  test('makeGmail picks by the environment', () {
    environment['DRAFT_STUDIO_GMAIL'] = 'fake';
    expect(makeGmail(tmp), isA<FakeGmail>());
    environment['DRAFT_STUDIO_CLAUDE_BIN'] = '/x/claude';
    environment['DRAFT_STUDIO_GMAIL'] = 'cli';
    expect((makeGmail(tmp) as CliGmail).binary, '/x/claude');
    environment.remove('DRAFT_STUDIO_GMAIL');
    expect(makeGmail(tmp), isA<CliGmail>());
    environment['DRAFT_STUDIO_GMAIL'] = 'zzz';
    expect(() => makeGmail(tmp), throwsA(isA<ValueError>()));
  });

  test('a set but empty DRAFT_STUDIO_GMAIL is refused, like in Python', () {
    environment['DRAFT_STUDIO_GMAIL'] = '';
    expect(() => makeGmail(tmp), throwsA(isA<ValueError>()));
  });
}
