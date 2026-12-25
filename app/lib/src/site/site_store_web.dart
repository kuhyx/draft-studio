/// The IndexedDB behind the demo: same database, store and record shapes as
/// before, so drafts that visitors already have stay readable.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'package:draft_studio_app/src/site/site_store.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:web/web.dart' as web;

@JS('JSON.stringify')
external JSString _stringify(JSAny? value);

@JS('JSON.parse')
external JSAny? _parse(JSString text);

/// The visitor's drafts in IndexedDB.
class IndexedDbStore implements SiteStore {
  static const _name = 'draft-studio-site';
  static const _store = 'kv';

  late final Future<web.IDBDatabase> _db = _open();

  Future<web.IDBDatabase> _open() {
    final done = Completer<web.IDBDatabase>();
    final request = web.window.indexedDB.open(_name, 1);
    void upgrade(web.Event _) =>
        (request.result! as web.IDBDatabase).createObjectStore(_store);
    void success(web.Event _) =>
        done.complete(request.result! as web.IDBDatabase);
    void failed(web.Event _) => done.completeError(StateError('indexedDB'));
    request
      ..onupgradeneeded = upgrade.toJS
      ..onsuccess = success.toJS
      ..onerror = failed.toJS;
    return done.future;
  }

  /// One request in its own transaction; done when that has committed.
  @visibleForTesting
  Future<JSAny?> run(
    String mode,
    web.IDBRequest Function(web.IDBObjectStore store) work,
  ) async {
    final transaction = (await _db).transaction(_store.toJS, mode);
    final request = work(transaction.objectStore(_store));
    final done = Completer<JSAny?>();
    void complete(web.Event _) => done.complete(request.result);
    void aborted(web.Event _) => done.completeError(StateError('indexedDB'));
    transaction
      ..oncomplete = complete.toJS
      ..onabort = aborted.toJS;
    return await done.future;
  }

  @override
  Future<Object?> get(String key) async {
    final found = await run('readonly', (s) => s.get(key.toJS));
    return found == null ? null : jsonDecode(_stringify(found).toDart);
  }

  @override
  Future<void> put(String key, Object? value) async => await run(
    'readwrite',
    (s) => s.put(_parse(jsonEncode(value).toJS), key.toJS),
  );

  @override
  Future<void> delete(String key) async =>
      await run('readwrite', (s) => s.delete(key.toJS));

  @override
  Future<List<String>> list(String prefix) async {
    final keys = await run('readonly', (s) => s.getAllKeys());
    return [
      for (final key in (keys! as JSArray<JSString>).toDart)
        if (key.toDart.startsWith(prefix)) key.toDart,
    ];
  }

  @override
  Future<T> locked<T>(Future<T> Function() work) async {
    late T result;
    JSPromise<JSAny?> alone(web.Lock? _) => work().then<JSAny?>((value) {
      result = value;
      return null;
    }).toJS;
    await web.window.navigator.locks.request(_name, alone.toJS).toDart;
    return result;
  }
}
