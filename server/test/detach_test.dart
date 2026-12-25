/// detach: a command as its own transient systemd --user unit.
library;

import 'dart:async';
import 'dart:io';

import 'package:draft_studio_server/src/detach.dart';
import 'package:test/test.dart';

import 'support/gmail_fixtures.dart';

const _env = {
  'PATH': '/bin',
  'HOME': '/h',
  'DRAFT_STUDIO_DATA': '/d',
  'SECRET': 'x',
  'DISPLAY': ':9',
};

void main() {
  test('the unit is collected, named and gets only the listed env', () async {
    final run = Rec('');
    await systemdSpawn(
      'ds-call-a',
      ['python3', '-m', 'x'],
      '/l/out.log',
      cwd: '/w',
      run: run.run,
      environ: _env,
    );
    final cmd = run.argv;
    expect(cmd.take(3), ['systemd-run', '--user', '--collect']);
    expect(
      cmd,
      containsAll([
        '--unit=ds-call-a',
        '--working-directory=/w',
        '--setenv=DRAFT_STUDIO_DATA=/d',
        '--setenv=DISPLAY=:9',
        '--property=StandardOutput=append:/l/out.log',
      ]),
    );
    expect(cmd.where((a) => a.contains('SECRET')), isEmpty);
    expect(cmd.sublist(cmd.indexOf('--') + 1), ['python3', '-m', 'x']);
    expect(run.timeout, startTimeout);
  });

  test('no log means no output property', () async {
    final run = Rec('');
    await systemdSpawn('u', ['true'], null, run: run.run);
    expect(run.argv.where((a) => a.startsWith('--property')), isEmpty);
    expect(run.argv, contains('--working-directory=${Directory.current.path}'));
  });

  test('a unit that did not start is a loud error', () async {
    Future<ProcessResult> missing(
      List<String> argv, {
      Duration? timeout,
      String? workingDirectory,
      Map<String, String>? env,
    }) async => throw const ProcessException('systemd-run', []);
    Future<ProcessResult> slow(
      List<String> argv, {
      Duration? timeout,
      String? workingDirectory,
      Map<String, String>? env,
    }) async => throw TimeoutException('slow');
    for (final run in [Rec('', code: 1).run, missing, slow]) {
      await expectLater(
        systemdSpawn('u', ['true'], null, run: run, environ: {}),
        throwsA(isA<DetachError>()),
      );
    }
  });

  test('selfCommand starts this same program', () {
    expect(selfCommand(['callrun', 'd'], executable: '/r/draft_studio'), [
      '/r/draft_studio',
      'callrun',
      'd',
    ]);
    expect(
      selfCommand(
        ['x'],
        executable: '/sdk/bin/dart',
        script: Uri.file('/s/bin/draft_studio.dart'),
      ),
      ['/sdk/bin/dart', '/s/bin/draft_studio.dart', 'x'],
    );
    expect(selfCommand(['x']).last, 'x');
  });
}
