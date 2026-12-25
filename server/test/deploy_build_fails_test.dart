// A build that did not run must never go live (2026-12-24: a queued build
// left an empty page live for 8 minutes).

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  test('a build still in the queue leaves the live release alone', () async {
    final folder = Directory.systemTemp.createTempSync('deploy');
    addTearDown(() => folder.deleteSync(recursive: true));
    final releases = p.join(folder.path, 'release');
    Directory(p.join(releases, 'build.old')).createSync(recursive: true);
    final live = Link(p.join(releases, 'live'))..createSync('build.old');
    File(p.join(folder.path, 'scripts', 'build.sh'))
      ..createSync(recursive: true)
      ..writeAsStringSync('exit 75\n');

    final run = await Process.run(
      'bash',
      [p.join('..', 'scripts', 'deploy.sh')],
      environment: {
        ...Platform.environment,
        'DS_REPO': folder.path,
        'DS_RELEASES': releases,
        'DS_BUILD': 'new',
        'DS_NO_PULL': '1',
        'DS_UNIT': 'draft-studio-none.service',
        'DS_PORT': '1',
      }..remove('DS_SRC'),
      includeParentEnvironment: false,
    );

    expect(run.exitCode, 75, reason: '${run.stderr}');
    expect(live.targetSync(), 'build.old');
    expect(Directory(p.join(releases, 'build.new')).existsSync(), isFalse);
  });
}
