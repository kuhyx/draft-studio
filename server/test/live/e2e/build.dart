/// What a run builds once: the Flutter page and the compiled server, each
/// skipped while it is newer than its sources.
library;

import 'dart:io';

import 'package:path/path.dart' as p;

/// The repository, seen from `server/`, where `dart test` runs.
final String repo = p.dirname(Directory.current.path);

/// Never /tmp (tmpfs): profiles and data folders live under the scratch root.
final String scratchRoot =
    Platform.environment['DS_E2E_TMP'] ??
    p.join(
      Platform.environment['HOME']!,
      'data/claude-scratch/draft-studio-e2e',
    );

/// A fresh folder under [scratchRoot].
Directory scratchDir(String prefix) {
  Directory(scratchRoot).createSync(recursive: true);
  return Directory(scratchRoot).createTempSync(prefix);
}

bool _newerThan(File built, List<String> sources) {
  if (!built.existsSync()) return false;
  final at = built.lastModifiedSync();
  return sources.every((source) {
    final dir = Directory(source);
    final files = dir.existsSync()
        ? dir.listSync(recursive: true).whereType<File>()
        : [File(source)];
    return files.every(
      (file) => !file.existsSync() || file.lastModifiedSync().isBefore(at),
    );
  });
}

Future<void> _run(List<String> argv, String folder) async {
  final done = await Process.run(
    argv.first,
    argv.sublist(1),
    workingDirectory: folder,
  );
  if (done.exitCode != 0) {
    throw StateError('${argv.join(' ')}: ${done.stdout}${done.stderr}');
  }
}

/// The built page, in a folder of these tests (never the one a live unit
/// serves). A build that fails leaves the last good one in place.
Future<String> buildPage() async {
  final app = p.join(repo, 'app');
  final web = p.join(scratchRoot, 'web');
  final next = p.join(scratchRoot, 'web-next');
  final stamp = File(p.join(web, '.e2e-stamp'));
  final sources = [
    for (final name in ['lib', 'web', 'fonts', 'pubspec.yaml', 'pubspec.lock'])
      p.join(app, name),
    p.join(repo, 'flutter', 'lib'),
    p.join(repo, 'flutter', 'pubspec.yaml'),
  ];
  if (_newerThan(stamp, sources)) return web;
  // Stamped with the start: an edit made during the build builds again.
  final started = DateTime.now();
  try {
    await _run([
      'flutter',
      'build',
      'web',
      '--release',
      '--no-web-resources-cdn',
      '-o',
      next,
    ], app);
  } on StateError catch (e) {
    if (!stamp.existsSync()) rethrow;
    stderr.writeln('THE PAGE DID NOT BUILD, testing the last good one: $e');
    return web;
  }
  final old = Directory(web);
  if (old.existsSync()) old.deleteSync(recursive: true);
  Directory(next).renameSync(web);
  stamp
    ..writeAsStringSync('')
    ..setLastModifiedSync(started);
  return web;
}

/// The compiled server.
Future<String> buildServer() async {
  final server = p.join(repo, 'server');
  final program = p.join(scratchRoot, 'bin', 'draft_studio');
  final sources = [
    for (final name in ['lib', 'bin', 'pubspec.lock']) p.join(server, name),
  ];
  if (!_newerThan(File(program), sources)) {
    Directory(p.dirname(program)).createSync(recursive: true);
    await _run([
      'dart',
      'compile',
      'exe',
      'bin/draft_studio.dart',
      '-o',
      program,
    ], server);
  }
  return program;
}
