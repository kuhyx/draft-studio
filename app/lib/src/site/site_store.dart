/// Where the browser demo keeps the visitor's drafts.
library;

import 'dart:convert';

/// A small key to JSON value store: `draft:<id>`, `asset:<id>/<name>` (a data
/// URL), `trash:<id>` and `seeded`, as the demo has always named them.
abstract interface class SiteStore {
  /// The value of [key], or null.
  Future<Object?> get(String key);

  /// Stores [value] under [key].
  Future<void> put(String key, Object? value);

  /// Removes [key].
  Future<void> delete(String key);

  /// All keys that start with [prefix].
  Future<List<String>> list(String prefix);

  /// Runs [work] alone: one read-change-write at a time, across tabs too.
  Future<T> locked<T>(Future<T> Function() work);
}

/// A [SiteStore] that lives as long as the page; for tests.
class MemoryStore implements SiteStore {
  final Map<String, String> _values = {};
  Future<void> _queue = Future.value();

  @override
  Future<Object?> get(String key) async => switch (_values[key]) {
    null => null,
    final text => jsonDecode(text),
  };

  @override
  Future<void> put(String key, Object? value) async =>
      _values[key] = jsonEncode(value);

  @override
  Future<void> delete(String key) async => _values.remove(key);

  @override
  Future<List<String>> list(String prefix) async => [
    for (final key in _values.keys)
      if (key.startsWith(prefix)) key,
  ];

  @override
  Future<T> locked<T>(Future<T> Function() work) {
    final next = _queue.then((_) => work());
    _queue = next.then<void>((_) {}, onError: (_) {});
    return next;
  }
}
