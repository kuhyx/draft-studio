import 'dart:async';

import 'package:draft_studio_server/src/lock.dart';
import 'package:test/test.dart';

void main() {
  test('work runs one at a time, in order, and a failure frees it', () async {
    final lock = Lock();
    final gate = Completer<void>();
    final seen = <int>[];
    final first = lock.run(() async {
      await gate.future;
      seen.add(1);
    });
    final second = lock.run<void>(() => throw StateError('x'));
    final third = lock.run(() => seen.add(3));
    expect(lock.locked, isTrue);
    expect(seen, isEmpty);
    gate.complete();
    await expectLater(second, throwsStateError);
    await Future.wait([first, third]);
    expect(seen, [1, 3]);
    expect(lock.locked, isFalse);
  });
}
