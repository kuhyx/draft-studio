/// `tests/test_e2e_order.py`: the tests of one page file are a script (one
/// server and browser, state handed on), so they run in source order and the
/// files one at a time. `dart test` does both unless its settings say
/// otherwise; Python's `order.py` undid a pytest plugin that has no
/// counterpart here.
library;

import 'dart:io';

import 'package:test/test.dart';

void main() {
  final settings = File('dart_test.yaml').readAsStringSync();

  test('the live preset runs one file at a time', () {
    final live = settings.split('\npresets:\n').last.split('\n  live:\n').last;
    expect(live, matches(RegExp(r'^    concurrency: 1$', multiLine: true)));
  });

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
