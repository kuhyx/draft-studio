import 'dart:convert';
import 'dart:io';

import 'package:draft_studio_server/src/clock.dart';
import 'package:draft_studio_server/src/group.dart';
import 'package:test/test.dart';

void main() {
  test('kills the program and what it started', () async {
    final leader = await startGroup(['sh', '-c', r'sleep 60 & echo $!; wait']);
    final child = int.parse(
      await leader.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .first,
    );
    expect(File('/proc/$child/stat').existsSync(), isTrue);

    expect(killGroup(leader), isTrue);
    expect(await leader.exitCode, -9);
    // The orphan goes to init, which may take a moment to reap it.
    for (var i = 0; i < 100 && _lives(child); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(_lives(child), isFalse);
    expect(killGroup(leader), isFalse);
  });

  test('gives the program only the environment it was handed', () async {
    final leader = await startGroup(
      ['/usr/bin/env'],
      env: {'PATH': '/usr/bin:/bin', 'ONLY': 'this'},
    );
    final lines = const LineSplitter().convert(
      await leader.stdout.transform(utf8.decoder).join(),
    );
    expect(lines, unorderedEquals(['PATH=/usr/bin:/bin', 'ONLY=this']));
  });

  test('the deadline clock only goes forward', () async {
    final before = monotonic();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(monotonic() - before, greaterThanOrEqualTo(0.02));
  });
}

bool _lives(int pid) {
  final stat = File('/proc/$pid/stat');
  try {
    return !stat.readAsStringSync().contains(') Z ');
  } on FileSystemException {
    return false;
  }
}
