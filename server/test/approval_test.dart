/// Approval: kuhy marks the exact draft.md bytes as approved; any content edit
/// drops it. The consumer is kuhy's outbound-message hook; `_hookAllows`
/// mirrors its `approval_problem()` so these tests pin the on-disk contract.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:draft_studio_server/src/approval.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/store.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/app.dart';
import 'support/temp.dart';

const _hello = 'Dzień dobry, Anno.\n';

Matcher _refuses(String code) =>
    throwsA(isA<ApprovalError>().having((e) => e.code, 'code', code));

Json _metaOf(Json state) => state['meta']! as Json;

String _hashOf(Store store, String id) {
  final file = File(p.join(store.dir(id), 'draft.md'));
  return '${sha256.convert(file.readAsBytesSync())}';
}

bool _hookAllows(Store store, String id) {
  final meta = jsonDecode(
    File(p.join(store.dir(id), 'meta.json')).readAsStringSync(),
  ) as Map;
  return meta['phase'] == 'approved' &&
      '${meta['approvedSha256'] ?? ''}'.toLowerCase() == _hashOf(store, id);
}

String _editing(Store store, [String text = _hello]) {
  final id = store.create('mail')['id']! as String;
  store.save(id, {
    'text': text,
    'phase': editing,
    'to': 'a@b.pl',
    'subject': 'S',
  });
  return id;
}

void main() {
  late Store store;
  late String id;
  setUp(() {
    ownEnvironment();
    store = tempStore();
    id = _editing(store);
  });

  String text() => store.get(id)['text']! as String;

  test('approve hashes the bytes on disk', () {
    final version = _metaOf(store.get(id))['version'];
    final state = approve(store, id, _hello);
    expect(_metaOf(state)['phase'], 'approved');
    expect(_metaOf(state)['approvedSha256'], _hashOf(store, id));
    expect(state['approved'], isTrue);
    expect(store.get(id)['approved'], isTrue);
    expect(_hookAllows(store, id), isTrue);
    // Not a text version: undo never walks onto it.
    expect(_metaOf(state)['version'], version);
    expect(store.history(id).last['type'], 'approve');
  });

  test('changed text drops the approval', () {
    approve(store, id, text());
    final state = store.save(id, {'text': 'Dzień dobry, Anno!\n'});
    expect(_metaOf(state)['phase'], 'editing');
    expect(_metaOf(state), isNot(contains('approvedSha256')));
    expect(state['approved'], isFalse);
    expect(_hookAllows(store, id), isFalse);
  });

  test('an identical save keeps it: autosave resends everything', () {
    final seen = text();
    approve(store, id, seen);
    final state = store.save(id, {
      'text': seen,
      'to': 'a@b.pl',
      'subject': 'S',
      'lang': 'pl',
      'claude': [
        [0, 3],
      ],
    });
    expect(state['approved'], isTrue);
    expect(_hookAllows(store, id), isTrue);
  });

  for (final field in ['to', 'subject']) {
    test('a changed $field drops the approval', () {
      approve(store, id, text());
      final state = store.save(id, {field: 'other'});
      expect(state['approved'], isFalse);
      expect(_metaOf(state)['phase'], 'editing');
    });
  }

  test('restoring other text drops the approval', () {
    store.save(id, {'text': 'second'});
    approve(store, id, 'second');
    final old = store.history(id).firstWhere((h) => h['text'] == _hello);
    expect(store.restore(id, old['v']! as int)['approved'], isFalse);
    expect(_hookAllows(store, id), isFalse);
  });

  test('a save cannot set approved', () {
    expect(
      () => store.save(id, {'phase': 'approved'}),
      throwsA(predicate((e) => '$e'.contains('approve'))),
    );
    expect(_metaOf(store.get(id))['phase'], 'editing');
  });

  test('a save of another phase clears the hash', () {
    approve(store, id, text());
    final state = store.save(id, {'phase': 'editing'});
    expect(state['approved'], isFalse);
    expect(_metaOf(state), isNot(contains('approvedSha256')));
  });

  test('a tampered file is not approved, nor sent', () {
    approve(store, id, text());
    File(p.join(store.dir(id), 'draft.md')).writeAsStringSync('swapped');
    expect(store.get(id)['approved'], isFalse);
    expect(() => approvedMail(store, id), _refuses('stale'));
  });

  test('stale text and an early phase are refused', () {
    expect(
      () => approve(store, id, 'what the editor showed before the save'),
      _refuses('stale'),
    );
    final fresh = store.create('text')['id']! as String;
    expect(() => approve(store, fresh, ''), _refuses('bad-phase'));
    expect(_hookAllows(store, id), isFalse);
  });

  test('approve twice, send, unapprove', () {
    expect(() => approvedMail(store, id), _refuses('not-approved'));
    approve(store, id, text());
    approve(store, id, text());
    expect(store.get(id)['approved'], isTrue);
    final (meta, sent) = approvedMail(store, id);
    expect((meta['phase'], sent), ('approved', _hello));
    final state = unapprove(store, id);
    expect(state['approved'], isFalse);
    expect(_metaOf(state)['phase'], 'editing');
    expect(_metaOf(state), isNot(contains('approvedSha256')));
    final entries = store.history(id).length;
    expect(unapprove(store, id)['approved'], isFalse);
    expect(store.history(id), hasLength(entries));
    final types = [for (final h in store.history(id)) h['type']];
    expect(types.sublist(types.length - 3), [
      'approve',
      'approve',
      'unapprove',
    ]);
  });

  test('a linked image that is not stored is refused', () {
    const linked = '![](assets/gone.png)';
    store.save(id, {'text': linked});
    expect(() => approve(store, id, linked), _refuses('missing-asset'));
  });

  test('the hash is of the file bytes, CRLF and non-ASCII too', () {
    final other = _editing(store, 'Grüße\r\nzażółć\n');
    expect(store.get(other)['text'], 'Grüße\nzażółć\n');
    approve(store, other, 'Grüße\nzażółć\n');
    final raw = File(p.join(store.dir(other), 'draft.md')).readAsBytesSync();
    expect(raw, utf8.encode('Grüße\r\nzażółć\n'));
    expect(store.meta(other)['approvedSha256'], '${sha256.convert(raw)}');
  });

  test('the approve routes', () async {
    final app = await startApp();
    final did = _editing(app.store);
    Future<Answer> approving(String text) =>
        app.call('POST', '/api/drafts/$did/approve', {'text': text});
    final (status, out) = await approving(_hello);
    final state = out! as Json;
    expect((status, state['approved']), (200, true));
    expect(_metaOf(state)['phase'], 'approved');
    final (_, got) = await app.call('GET', '/api/drafts/$did');
    expect((got! as Json)['approved'], isTrue);
    expect(_hookAllows(app.store, did), isTrue);
    final (put, edited) = await app.call('PUT', '/api/drafts/$did', {
      'text': '${_hello}x',
    });
    expect((put, (edited! as Json)['approved']), (200, false));
    await approving('${_hello}x');
    final (undone, back) = await app.call(
      'POST',
      '/api/drafts/$did/unapprove',
      <String, Object?>{},
    );
    expect((undone, (back! as Json)['approved']), (200, false));
  });

  test('the approve route errors', () async {
    final app = await startApp();
    final did = _editing(app.store);
    final (_, made) = await app.call('POST', '/api/drafts', {'kind': 'text'});
    final fresh = (made! as Json)['id']! as String;
    final cases = <(String, String, Object?, int, String?)>[
      ('POST', '$did/approve', {'text': 'old'}, 409, 'stale'),
      ('POST', '$did/approve', <String, Object?>{}, 400, 'bad-text'),
      ('POST', '$fresh/approve', {'text': ''}, 409, 'bad-phase'),
      ('PUT', did, {'phase': 'approved'}, 400, 'bad-save'),
      ('POST', 'nope000000/approve', {'text': ''}, 404, null),
      ('GET', '$did/approve', null, 404, null),
    ];
    for (final (method, path, body, status, error) in cases) {
      final (code, out) = await app.call(method, '/api/drafts/$path', body);
      expect(code, status, reason: path);
      if (error != null) expect(out, {'error': error}, reason: path);
    }
  });
}
