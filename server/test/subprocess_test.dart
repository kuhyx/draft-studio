/// runProcess, against a real shell.
library;

import 'dart:async';
import 'dart:io';

import 'package:draft_studio_server/src/env.dart';
import 'package:draft_studio_server/src/subprocess.dart';
import 'package:test/test.dart';

import 'support/temp.dart';

void main() {
  setUp(ownEnvironment);

  Future<ProcessResult> sh(
    String script, {
    Duration? timeout,
    String? cwd,
    Map<String, String>? env,
  }) => runProcess(
    ['/bin/sh', '-c', script],
    timeout: timeout,
    workingDirectory: cwd,
    env: env,
  );

  test('hands back the exit code and both outputs', () async {
    final done = await sh('echo out; echo err >&2; exit 3');
    expect((done.exitCode, done.stdout, done.stderr), (3, 'out\n', 'err\n'));
  });

  test('closes the input', () async {
    final done = await sh('cat', timeout: const Duration(seconds: 20));
    expect(done.stdout, '');
  });

  test('runs in the folder with our environment or the given one', () async {
    final dir = tempDir();
    environment['DS_PROBE'] = 'mine';
    final own = await sh(r'echo "$DS_PROBE"; pwd', cwd: dir);
    expect(own.stdout, 'mine\n$dir\n');
    final given = await sh(r'echo "[$DS_PROBE]"', env: {'A': 'b'});
    expect(given.stdout, '[]\n');
  });

  test('kills a command that takes too long', () async {
    await expectLater(
      sh('exec sleep 30', timeout: const Duration(milliseconds: 100)),
      throwsA(isA<TimeoutException>()),
    );
  });

  test('a program that is not there', () async {
    await expectLater(
      runProcess(['/nope/x']),
      throwsA(isA<ProcessException>()),
    );
  });

  test('errorTail is the end of the error output', () {
    final done = ProcessResult(1, 1, '', '  abcdef\n');
    expect(errorTail(done, 3), 'def');
    expect(errorTail(done, 10), 'abcdef');
  });
}
