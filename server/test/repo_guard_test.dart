// No draft, history or token file can be committed to this public repo.

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const _dataPaths = [
  'drafts/abc/draft.md',
  'x/meta.json',
  'x/history.jsonl',
  'notes.draft.md',
  'trash/abc/draft.md',
  'data/whatever.md',
  'gmail.json',
  'gmail-fake.json',
  'oauth_token.json',
];

final String _repo = p.normalize(p.absolute('..'));
final String _guard = p.join(_repo, 'scripts', 'guard_no_drafts.sh');

/// Without the variables git gives its hooks: they would point every call at
/// the repo of the commit that is being made.
final Map<String, String> _environ = {
  for (final MapEntry(:key, :value) in Platform.environment.entries)
    if (!key.startsWith('GIT_')) key: value,
};

Future<ProcessResult> _run(String folder, String program, List<String> args) =>
    Process.run(
      program,
      args,
      workingDirectory: folder,
      environment: _environ,
      includeParentEnvironment: false,
    );

void main() {
  late Directory folder;

  setUp(() async {
    folder = Directory.systemTemp.createTempSync('repo-guard');
    addTearDown(() => folder.deleteSync(recursive: true));
    expect((await _run(folder.path, 'git', ['init', '-q'])).exitCode, 0);
  });

  test('the ignore list covers every place of user data', () async {
    for (final path in _dataPaths) {
      final args = ['check-ignore', '--no-index', '-q', path];
      final result = await _run(_repo, 'git', args);
      expect(result.exitCode, 0, reason: '$path is not ignored');
    }
  });

  test('no tracked file is user data', () async {
    final listed = await _run(_repo, 'git', ['ls-files']);
    final tracked = '${listed.stdout}'.trim().split('\n');
    expect(tracked, contains('scripts/guard_no_drafts.sh'));
    final result = await _run(_repo, 'bash', [_guard, '--paths', ...tracked]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
  });

  for (final path in _dataPaths) {
    test('a forced add of $path is blocked', () async {
      File(p.join(_repo, '.gitignore')).copySync('${folder.path}/.gitignore');
      File(p.join(folder.path, path))
        ..createSync(recursive: true)
        ..writeAsStringSync('secret draft\n');
      final added = await _run(folder.path, 'git', ['add', '-f', path]);
      expect(added.exitCode, 0);
      final result = await _run(folder.path, 'bash', [_guard]);
      expect(result.exitCode, 1);
      expect(result.stderr, contains(path));
    });
  }

  test('code passes', () async {
    File(p.join(folder.path, 'app.dart')).writeAsStringSync('const x = 1;\n');
    await _run(folder.path, 'git', ['add', 'app.dart']);
    final result = await _run(folder.path, 'bash', [_guard]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
  });
}
