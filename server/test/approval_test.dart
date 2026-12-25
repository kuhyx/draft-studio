import 'dart:io';

import 'package:draft_studio_server/src/approval.dart';
import 'package:draft_studio_server/src/store.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/temp.dart';

Matcher refuses(String code) =>
    throwsA(isA<ApprovalError>().having((e) => e.code, 'code', code));

void main() {
  late Store store;
  late String id;
  setUp(() {
    ownEnvironment();
    store = tempStore();
    id = store.create('text')['id']! as String;
  });

  void write(String text) => store.save(id, {'text': text, 'phase': editing});

  test('approve, send, unapprove', () {
    expect(() => approve(store, id, ''), refuses('bad-phase'));
    write('Hello');
    expect(() => approvedMail(store, id), refuses('not-approved'));
    expect(() => approve(store, id, 'other'), refuses('stale'));
    approve(store, id, 'Hello');
    final (meta, text) = approvedMail(store, id);
    expect(text, 'Hello');
    expect(meta['phase'], approved);
    expect(store.meta(id)['approvedSha256'], isNotNull);
    unapprove(store, id);
    expect(store.meta(id)['phase'], editing);
    expect(store.meta(id).containsKey('approvedSha256'), isFalse);
    unapprove(store, id);
    expect(store.meta(id)['phase'], editing);
  });

  test('a write past the store is stale', () {
    write('Hello');
    approve(store, id, 'Hello');
    File(p.join(store.dir(id), 'draft.md')).writeAsStringSync('tampered');
    expect(() => approvedMail(store, id), refuses('stale'));
  });

  test('a linked image that is not stored is refused', () {
    write('![](assets/gone.png)');
    expect(
      () => approve(store, id, '![](assets/gone.png)'),
      refuses('missing-asset'),
    );
  });
}
