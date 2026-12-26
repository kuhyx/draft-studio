/// The tests of one page file are a script (one server and browser, state
/// handed on), so they run in source order and a file is never split. `dart
/// test` does that unless its settings say otherwise. Files have a server and
/// a browser each, so they run side by side.
library;

import 'dart:io';

import 'package:test/test.dart';

void main() {
  final settings = File('dart_test.yaml').readAsStringSync();

  test('no setting shuffles the tests or splits a file', () {
    for (final key in [
      'test_randomize_ordering_seed',
      'total_shards',
      'shard_index',
    ]) {
      expect(settings, isNot(contains(key)));
    }
  });
}
