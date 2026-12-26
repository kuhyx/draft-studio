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
    throw ProcessException(
      argv.first,
      argv.sublist(1),
      '${done.stdout}${done.stderr}',
      done.exitCode,
    );
  }
}

/// Runs [body] while no other test file or run is in the same one: the first
/// builds, the rest find its result. The files of one run are isolates of one
/// process, which a file lock does not keep apart; creating a file does. It
/// names its process, so one left by a killed run holds nobody up.
Future<T> _alone<T>(String name, Future<T> Function() body) async {
  Directory(scratchRoot).createSync(recursive: true);
  final lock = File(p.join(scratchRoot, '$name.lock'));
  while (true) {
    try {
      lock
        ..createSync(exclusive: true)
        ..writeAsStringSync('$pid');
      break;
    } on FileSystemException {
      if (_abandoned(lock)) {
        try {
          lock.deleteSync();
        } on FileSystemException {
          // Another waiter removed it first.
        }
        continue;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
  try {
    return await body();
  } finally {
    lock.deleteSync();
  }
}

/// Whether the process that made [lock] is gone. One without a number yet is
/// being made right now, or its maker died in that moment: 2 seconds tell.
bool _abandoned(File lock) {
  try {
    final owner = int.tryParse(lock.readAsStringSync());
    if (owner != null) return !Directory('/proc/$owner').existsSync();
    return DateTime.now().difference(lock.lastModifiedSync()).inSeconds >= 2;
  } on FileSystemException {
    return false; // It was released in between.
  }
}

/// The built page, in a folder of these tests (never the one a live unit
/// serves). Each build gets a folder of its own, so a run beside this one
/// keeps the page it serves. A build that fails leaves the last good one.
Future<String> buildPage() => _alone('page', _buildPage);

Future<String> _buildPage() async {
  final app = p.join(repo, 'app');
  final sources = [
    for (final name in ['lib', 'web', 'fonts', 'pubspec.yaml', 'pubspec.lock'])
      p.join(app, name),
    p.join(repo, 'flutter', 'lib'),
    p.join(repo, 'flutter', 'pubspec.yaml'),
  ];
  Directory(scratchRoot).createSync(recursive: true);
  // Only finished builds carry the stamp; the newest sorts last.
  final done = [
    for (final dir in Directory(scratchRoot).listSync().whereType<Directory>())
      if (p.basename(dir.path).startsWith('page-') &&
          File(p.join(dir.path, '.e2e-stamp')).existsSync())
        dir.path,
  ]..sort();
  final last = done.lastOrNull;
  if (last != null && _newerThan(File(p.join(last, '.e2e-stamp')), sources)) {
    return last;
  }
  // Stamped with the start: an edit made during the build builds again.
  final started = DateTime.now();
  final next = p.join(scratchRoot, 'page-${started.microsecondsSinceEpoch}');
  try {
    await _run([
      'flutter',
      'build',
      'web',
      '--release',
      '--no-web-resources-cdn',
      '--no-wasm-dry-run',
      '-o',
      next,
    ], app);
  } on ProcessException catch (e) {
    if (last == null) rethrow;
    stderr.writeln('THE PAGE DID NOT BUILD, testing the last good one: $e');
    return last;
  }
  File(p.join(next, '.e2e-stamp'))
    ..writeAsStringSync('')
    ..setLastModifiedSync(started);
  // Older ones than the two before may no longer be served by anyone.
  for (final old in done.take(done.length > 2 ? done.length - 2 : 0)) {
    try {
      Directory(old).deleteSync(recursive: true);
    } on FileSystemException {
      // A run beside this one pruned it first.
    }
  }
  return next;
}

/// The compiled server.
Future<String> buildServer() => _alone('server', _buildServer);

Future<String> _buildServer() async {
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
      '$program.$pid',
    ], server);
    File('$program.$pid').renameSync(program);
  }
  return program;
}
