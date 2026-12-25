import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

@JS('JSON.stringify')
external JSString _stringify(JSAny? value);

@JS('JSON.parse')
external JSAny? _parse(JSString text);

/// The unsaved copies of all tabs, in IndexedDB: what is written there
/// outlives a killed browser.
///
/// Database, store and key are those of the page before the Flutter one, so
/// its unsaved edits are found too (tab_copies.dart reads both shapes).
class CopyDb {
  static const _name = 'draft-studio';
  static const _store = 'unsaved';

  late final Future<web.IDBDatabase> _db = _open();

  Future<web.IDBDatabase> _open() {
    final done = Completer<web.IDBDatabase>();
    final request = web.window.indexedDB.open(_name, 1);
    void upgrade(web.Event _) =>
        (request.result! as web.IDBDatabase).createObjectStore(
          _store,
          web.IDBObjectStoreParameters(keyPath: ['id'.toJS, 'owner'.toJS].toJS),
        );
    void success(web.Event _) =>
        done.complete(request.result! as web.IDBDatabase);
    void failed(web.Event _) => done.completeError(StateError('indexedDB'));
    request
      ..onupgradeneeded = upgrade.toJS
      ..onsuccess = success.toJS
      ..onerror = failed.toJS;
    return done.future;
  }

  /// Runs [work] in one transaction, and says whether it is committed.
  Future<bool> _run(
    String mode,
    void Function(web.IDBObjectStore store) work,
  ) async {
    // One return, after the `try`: the web compiler puts a jump there, which
    // two returns would leave dead (and so never covered).
    var isKept = false;
    try {
      final transaction = (await _db).transaction(_store.toJS, mode);
      final done = Completer<bool>();
      void complete(web.Event _) => done.complete(true);
      void aborted(web.Event _) => done.complete(false);
      transaction
        ..oncomplete = complete.toJS
        ..onabort = aborted.toJS;
      try {
        work(transaction.objectStore(_store));
      } on Object {
        // Else what was asked before the refusal would still be committed.
        transaction.abort();
        rethrow;
      }
      // Not when the page finds the time: it may be gone by then.
      transaction.commit();
      isKept = await done.future;
    } on Object {
      // The database is broken, or storage is switched off.
    }
    return isKept;
  }

  /// The copies of [draft], as JSON.
  Future<List<String>> all(String draft) async {
    late final web.IDBRequest found;
    // Arrays sort after all strings, so this is every tab of the draft.
    final range = web.IDBKeyRange.bound(
      [draft.toJS].toJS,
      [draft.toJS, <JSAny?>[].toJS].toJS,
    );
    if (!await _run('readonly', (store) => found = store.getAll(range))) {
      return const [];
    }
    return [
      for (final copy in (found.result! as JSArray<JSAny?>).toDart)
        _stringify(copy).toDart,
    ];
  }

  /// Puts the JSON object [copy] in the place of the tab [owner] of [draft],
  /// or empties it for null, and removes those of the tabs [drop].
  Future<bool> keep(
    String draft,
    String owner,
    String? copy,
    List<String> drop,
  ) => _run('readwrite', (store) {
    for (final gone in [...drop, if (copy == null) owner]) {
      store.delete([draft.toJS, gone.toJS].toJS);
    }
    if (copy != null) store.put(_parse(copy.toJS));
  });
}
