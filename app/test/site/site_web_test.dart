@TestOn('browser')
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:draft_studio_app/src/site/site_store_web.dart';
import 'package:draft_studio_app/src/site/site_web.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web/web.dart' as web;

void main() {
  // First: no store of this page may hold the database open yet.
  test('a database that will not open is an error', () async {
    final newer = web.window.indexedDB.open('draft-studio-site', 2);
    final opened = Completer<void>();
    void success(web.Event _) => opened.complete();
    newer.onsuccess = success.toJS;
    await opened.future;
    (newer.result! as web.IDBDatabase).close();
    await expectLater(IndexedDbStore().get('t:a'), throwsStateError);
    web.window.indexedDB.deleteDatabase('draft-studio-site');
  });

  test('a write that is refused is an error', () async {
    final store = IndexedDbStore();
    Future<Object?> add() =>
        store.run('readwrite', (s) => s.add('x'.toJS, 't:taken'.toJS));
    await add();
    await expectLater(add(), throwsStateError);
    await store.delete('t:taken');
  });

  test('drafts stay in IndexedDB', () async {
    final store = IndexedDbStore();
    await store.put('t:a', {'n': 1});
    expect(await IndexedDbStore().get('t:a'), {'n': 1});
    expect(await store.list('t:'), ['t:a']);
    await store.delete('t:a');
    expect(await store.get('t:a'), isNull);
    expect(await store.locked(() async => 2), 2);
  });

  test('SHA-256 in hex', () async {
    expect(
      await sha256Hex(Uint8List.fromList('abc'.codeUnits)),
      'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    );
  });

  test('printing leaves the page in one hidden frame', () async {
    await printPage('one', '<p>1</p>');
    await printPage('two', '<p>2</p>');
    expect(web.document.querySelectorAll('#print').length, 1);
    expect(web.document.body!.getAttribute('data-pdf'), 'two');
  });
}
