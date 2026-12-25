/// `POST /api/drafts/<id>/gmail`: only an approved, unedited mail reaches
/// Gmail, images inline (`tests/test_api.py`), and the gate for mail approved
/// by an older build (`tests/test_invented_images.py`).
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:draft_studio_server/src/gmail.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/mail.dart';
import 'package:draft_studio_server/src/storebase.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/app.dart';
import 'support/imgdata.dart';

/// A Gmail that is down.
final class _Broken implements Gmail {
  @override
  Future<Json> upsert(Mail mail, String gmailId, String studioId) =>
      throw const GmailError('x');
}

Future<String> _make(App app, String kind) async {
  final (_, made) = await app.call('POST', '/api/drafts', {'kind': kind});
  return (made! as Json)['id']! as String;
}

Future<Answer> _approve(App app, String id) async {
  final text = app.store.get(id)['text']! as String;
  return await app.call('POST', '/api/drafts/$id/approve', {'text': text});
}

Future<void> _write(App app, String id, Json fields) async {
  await app.call('PUT', '/api/drafts/$id', fields);
}

Future<String> _mail(
  App app, {
  String text = 'Body',
  String to = 'a@b.c',
  bool approve = true,
}) async {
  final id = await _make(app, 'mail');
  await _write(app, id, {
    'text': text,
    'to': to,
    'subject': 'S',
    'phase': 'editing',
  });
  if (approve) expect((await _approve(app, id)).$1, 200);
  return id;
}

Future<Answer> _press(App app, String id) =>
    app.call('POST', '/api/drafts/$id/gmail', <String, Object?>{});

List<Object?> _of(Answer answer) => [answer.$1, answer.$2];

String _stored(App app, String id) =>
    (app.store.get(id)['meta']! as Json)['gmailDraftId']! as String;

void main() {
  Matcher refused(int status, String error) => equals([
    status,
    {'error': error},
  ]);

  test('unapproved mail is refused', () async {
    final app = await startApp();
    final id = await _mail(app, approve: false);
    expect(_of(await _press(app, id)), refused(409, 'not-approved'));
    expect(app.gmail.drafts(), isEmpty);
    expect(_stored(app, id), '');
  });

  test('an edit after approval is refused', () async {
    final app = await startApp();
    final id = await _mail(app);
    await _write(app, id, {'text': 'Body, edited'});
    expect(_of(await _press(app, id)), refused(409, 'not-approved'));
    expect(app.gmail.drafts(), isEmpty);
  });

  test('a file changed behind the server is refused', () async {
    final app = await startApp();
    final id = await _mail(app);
    File(p.join(app.store.root, 'drafts', id, 'draft.md'))
        .writeAsStringSync('Tampered');
    expect(_of(await _press(app, id)), refused(409, 'stale'));
    expect(app.gmail.drafts(), isEmpty);
  });

  test('an approved mail is saved, updated, and made anew', () async {
    final app = await startApp();
    final id = await _mail(
      app,
      text: 'Hi **Ann**,\nsee you.',
      to: 'a@b.c, d@e.f',
    );
    final (status, first) = await _press(app, id);
    final one = first! as Json;
    expect([status, one['created']], [200, true]);
    final box = app.gmail.drafts()[one['id']]!;
    expect(box, {
      'to': ['a@b.c', 'd@e.f'],
      'subject': 'S',
      'body': 'Hi Ann,\nsee you.',
      'htmlBody': '<p>Hi <strong>Ann</strong>,<br>\nsee you.</p>',
      'attachments': <Object?>[],
      'studioId': id,
    });
    await _write(app, id, {'text': 'Body 2'});
    await _approve(app, id);
    expect((await _press(app, id)).$2, {'id': one['id'], 'created': false});
    expect(app.gmail.drafts().values.single['body'], 'Body 2');
    File(app.gmail.path).writeAsStringSync('{}');
    final three = (await _press(app, id)).$2! as Json;
    expect(three['created'], true);
    expect(_stored(app, id), three['id']);
  });

  test('images go inline and replace the old draft', () async {
    final app = await startApp();
    final id = await _make(app, 'mail');
    final data = png();
    final name = app.store.addAsset(id, 'chart.png', data);
    await _write(app, id, {
      'text': 'Look:\n![chart](assets/$name)',
      'to': 'a@b.c',
      'subject': 'S',
      'phase': 'editing',
    });
    await _approve(app, id);
    final one = (await _press(app, id)).$2! as Json;
    final box = app.gmail.drafts()[one['id']]!;
    final path = File(p.join(app.store.root, 'drafts', id, 'assets', name))
        .resolveSymbolicLinksSync();
    expect(box['attachments'], [
      {
        'content': 'sha256:${sha256.convert(data)}:$path',
        'filename': name,
        'mimeType': 'image/png',
        'inline': true,
      },
    ]);
    expect(box['htmlBody'], contains('<img src="cid:att0" alt="chart">'));
    // A mail with files is never updated in place (that drops the files).
    final two = (await _press(app, id)).$2! as Json;
    expect(two['created'], true);
    expect(two['id'], isNot(one['id']));
    expect(app.gmail.drafts().keys, [two['id']]);
    expect(_stored(app, id), two['id']);
    final sent = [
      for (final entry in app.store.history(id).cast<Json>())
        if (entry['type'] == 'gmail') entry['id'],
    ];
    expect(sent, [one['id'], two['id']]);
  });

  test('a missing image, no recipient and the size cap', () async {
    final app = await startApp();
    final id = await _mail(app, text: '![](assets/gone.png)', approve: false);
    expect(_of(await _approve(app, id)), refused(409, 'missing-asset'));
    expect(_of(await _press(app, id)), refused(409, 'not-approved'));
    final lonely = await _make(app, 'mail');
    final small = app.store.addAsset(lonely, 'a.png', png());
    await _write(app, lonely, {
      'text': '![](assets/$small)',
      'phase': 'editing',
    });
    await _approve(app, lonely);
    expect(_of(await _press(app, lonely)), refused(400, 'no-recipient'));
    final big = await _make(app, 'mail');
    // Three files of 9 MB: each may be stored, together they are over the cap.
    final links = [
      for (var i = 1; i <= 3; i++)
        app.store.addAsset(
          big,
          'big$i.png',
          Uint8List(9 * 1024 * 1024)..setAll(0, png(width: 30 + i)),
        ),
    ].map((name) => '![](assets/$name)').join('\n');
    await _write(app, big, {'text': links, 'to': 'a@b.c', 'phase': 'editing'});
    await _approve(app, big);
    expect(_of(await _press(app, big)), refused(413, 'too-large'));
    expect(app.gmail.drafts(), isEmpty);
  });

  test('a text draft is refused and a Gmail failure is a 502', () async {
    final app = await startApp(mail: _Broken());
    final text = await _make(app, 'text');
    expect(_of(await _press(app, text)), refused(400, 'not-mail'));
    final id = await _mail(app);
    expect(_of(await _press(app, id)), refused(502, 'gmail'));
    expect(_stored(app, id), '');
  });

  test('a mail approved before the gate cannot leave', () async {
    final app = await startApp();
    final id = await _mail(
      app,
      text: 'Hi\n![](assets/gone.png)\n',
      approve: false,
    );
    final draft = p.join(app.store.root, 'drafts', id, 'draft.md');
    app.store.updateMeta(id, {
      'phase': 'approved',
      'approvedSha256': fileSha256(draft),
    });
    expect(_of(await _press(app, id)), refused(409, 'missing-asset'));
    expect((await app.call('GET', '/api/drafts/$id/export.pdf')).$1, 409);
    expect(app.gmail.drafts(), isEmpty);
  });
}
