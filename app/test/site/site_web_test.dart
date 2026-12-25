@TestOn('browser')
library;

import 'dart:typed_data';

import 'package:draft_studio_app/src/site/site_store_web.dart';
import 'package:draft_studio_app/src/site/site_web.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web/web.dart' as web;

void main() {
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
