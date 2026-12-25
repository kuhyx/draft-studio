/// The time as the data files hold it, and random ids.
library;

import 'dart:math';

final _random = Random.secure();
final _sinceStart = Stopwatch()..start();

/// Seconds since 1970, to the millisecond.
double now() => DateTime.now().millisecondsSinceEpoch / 1000;

/// Seconds on a clock that never jumps, for deadlines; only differences count.
double monotonic() => _sinceStart.elapsedMicroseconds / 1e6;

/// [bytes] random bytes in hex.
String tokenHex(int bytes) => [
  for (var i = 0; i < bytes; i++)
    _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
].join();
