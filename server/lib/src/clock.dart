/// The time as the data files hold it, and random ids.
library;

import 'dart:math';

final _random = Random.secure();

/// Seconds since 1970, to the millisecond.
double now() => DateTime.now().millisecondsSinceEpoch / 1000;

/// [bytes] random bytes in hex.
String tokenHex(int bytes) => [
  for (var i = 0; i < bytes; i++)
    _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
].join();
