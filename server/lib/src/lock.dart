/// A lock for work that waits in the middle.
library;

import 'dart:async';

/// Runs one piece of work at a time, in the order they came.
class Lock {
  Future<void> _last = Future.value();

  /// Whether work holds the lock.
  bool get locked => _held > 0;
  int _held = 0;

  /// Runs [work] once everything before it is done.
  Future<T> run<T>(FutureOr<T> Function() work) async {
    final before = _last;
    final done = Completer<void>();
    _last = done.future;
    _held++;
    await before;
    try {
      return await work();
    } finally {
      _held--;
      done.complete();
    }
  }
}
