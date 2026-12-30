/// Gmail button (`tests/e2e/test_gmail.py`): refused until approved, an edit
/// drops the approval, images go inline. The fake mailbox is the JSON file the
/// server writes next to the drafts.
@Tags(['live'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../support/imgdata.dart';
import 'editor.dart';
import 'env.dart';

void main() {
  final env = useEnv();

  /// The fake mailbox; with [draft], only what that draft wrote.
  Map<String, Draft> box([String draft = '']) {
    final file = File(p.join(env().server.data, 'gmail-fake.json'));
    if (!file.existsSync()) return {};
    final all = (jsonDecode(file.readAsStringSync()) as Draft)
        .cast<String, Draft>();
    return {
      for (final MapEntry(:key, :value) in all.entries)
        if (draft.isEmpty || value['studioId'] == draft) key: value,
    };
  }

  Future<(String, String)> openMail(String text, {List<int>? image}) async {
    final Env(:b, :base, :server) = env();
    final made = await server.post('/api/drafts', {'kind': 'mail'});
    final id = (made! as Draft)['id']! as String;
    var name = '';
    var body = text;
    if (image != null) {
      final asset = await server.upload(
        '/api/drafts/$id/assets?name=chart.png',
        image,
      );
      name = (asset! as Draft)['name']! as String;
      body = body.replaceAll('NAME', name);
    }
    await server.post('/api/drafts/$id', {
      'text': body,
      'to': 'ann@example.com',
      'subject': 'Hi',
      'phase': 'editing',
      'toAuthor': 'you',
      'subjectAuthor': 'you',
    }, method: 'PUT');
    await b.goto('$base/d/?id=$id');
    await env().inEditor();
    await env().written();
    return (id, name);
  }

  Future<void> approve(String id) async {
    final text = (await env().draft(id))['text'];
    final answer = await env().server.post('/api/drafts/$id/approve', {
      'text': text,
    });
    expect((answer! as Draft)['approved'], isTrue);
  }

  /// Clicks the button and waits for the status [want]; the mark is cleared
  /// first, so an older one does not count.
  Future<void> press(String want) async {
    final b = env().b;
    await b.js("document.body.dataset.status = ''");
    await b.click('#gmail');
    await b.wait(
      "document.body.dataset.status === '$want'",
      what: 'gmail $want',
    );
  }

  test('c24 c25 gmail needs approval, then updates', () async {
    final b = env().b;
    final (id, _) = await openMail('Hi Ann,\n**see** you.');
    await press('error'); // not approved yet: nothing reaches Gmail
    expect(box(), isEmpty);
    // It names the reason.
    final status = await b.find('#status-error-not-approved');
    expect(status.name, contains('Unapproved'));
    await approve(id);
    await press('done');
    var drafts = box();
    expect(drafts, hasLength(1));
    final MapEntry(key: gmailId, value: mail) = drafts.entries.single;
    expect(mail['to'], ['ann@example.com']);
    expect(mail['subject'], 'Hi');
    expect(mail['studioId'], id);
    expect(mail['body'], 'Hi Ann,\nsee you.');
    expect(mail['htmlBody'], '<p>Hi Ann,<br>\n<strong>see</strong> you.</p>');
    // An edit drops the approval: refused again, Gmail untouched.
    await env().caret((await env().doc()).length);
    await b.type(' More');
    await b.wait("document.body.dataset.status === 'saved'", what: 'saved');
    expect((await env().draft(id))['approved'], isFalse);
    await press('error');
    expect(box(), drafts);
    await approve(id);
    await press('done');
    drafts = box();
    expect(drafts.keys, [gmailId]);
    expect(drafts[gmailId]!['body'], endsWith(' More'));
    // Deleted in Gmail: the next press creates a new one.
    File(p.join(env().server.data, 'gmail-fake.json')).writeAsStringSync('{}');
    await press('done');
    expect(box(), hasLength(1));
    final meta = (await env().draft(id))['meta']! as Draft;
    expect(meta['gmailDraftId'], isNot(anyOf('', gmailId)));
  });

  test('gmail images inline and replaced', () async {
    final image = png(width: 6, height: 4);
    final (id, name) = await openMail(
      'Look:\n![chart](assets/NAME)',
      image: image,
    );
    await approve(id);
    await press('done');
    final MapEntry(key: gmailId, value: mail) = box(id).entries.single;
    final path = File(p.join(env().server.data, 'drafts', id, 'assets', name))
        .resolveSymbolicLinksSync();
    expect(mail['attachments'], [
      {
        'content': 'sha256:${sha256.convert(image)}:$path',
        'filename': name,
        'mimeType': 'image/png',
        'inline': true,
      },
    ]);
    expect(
      mail['htmlBody'],
      '<p>Look:<br>\n<img src="cid:att0" alt="chart"></p>',
    );
    expect(mail['body'], 'Look:');
    // Files cannot survive update_draft: a new draft replaces the stored one.
    await press('done');
    final newId = box(id).keys.single;
    expect(newId, isNot(gmailId));
    expect(((await env().draft(id))['meta']! as Draft)['gmailDraftId'], newId);
  });
}
