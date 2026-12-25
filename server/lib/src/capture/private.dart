/// Keep capture storage private and small.
///
/// The capture profile runs with `--password-store=basic`, so the cookies of
/// the sites kuhy logged into are protected by file permissions alone: its
/// directory (and the pending-requests directory, whose PNGs show those sites)
/// must be 0700 at every start and every launch. Spent permission requests are
/// pruned so screenshots of logged-in pages do not pile up.
library;

import 'dart:io';

import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/log.dart';
import 'package:path/path.dart' as p;

/// The mode of a private directory.
const privateMode = 448; // 0o700

/// How long a permission request is kept, in seconds.
const int maxAgeS = 7 * 24 * 3600;

/// Run `mkdir` or `chmod`: Dart cannot set a mode itself.
void modeTool(String tool, List<String> args) {
  final done = Process.runSync(tool, args);
  if (done.exitCode != 0) {
    throw FileSystemException('$tool failed: ${done.stderr}', args.last);
  }
}

/// Create [path] as 0700 if missing; chmod it to 0700 (and log) if it is
/// looser.
void ensurePrivate(String path) {
  if (!Directory(path).existsSync()) {
    modeTool('mkdir', ['-p', '-m', '700', '--', path]);
  }
  final mode = FileStat.statSync(path).mode & 4095;
  if (mode != privateMode) {
    modeTool('chmod', ['700', '--', path]);
    log.warning(
      'capture: $path was mode 0o${mode.toRadixString(8)}, set to 0o700',
    );
  }
}

/// Denied, granted (spent), older than [maxAgeS], or unreadable.
bool _expired(File record, double now) {
  try {
    final rec = jsonObject(record.readAsStringSync());
    if (rec['status'] != 'pending') return true;
    final created = rec['created'];
    return created is! num || now - created > maxAgeS;
  } on Object catch (_) {
    return true;
  }
}

List<File> _files(String directory) =>
    Directory(directory).listSync().whereType<File>().toList();

/// Delete expired request records with their shots, then stray shots and temp
/// files; returns the number of records removed.
///
/// [keep]: request ids a held answer still waits on (a granted one whose re-run
/// a restart cut is resumed from its record). Only the store's own file shapes
/// (16 characters .json/.png, .name.tmp) are touched.
int prune(String directory, {double? now, Iterable<String> keep = const []}) {
  if (!Directory(directory).existsSync()) return 0;
  final stamp = now ?? DateTime.now().microsecondsSinceEpoch / 1e6;
  bool shaped(File file, String suffix) {
    final name = p.basename(file.path);
    return name.length == 16 + suffix.length && name.endsWith(suffix);
  }

  var removed = 0;
  for (final record in _files(directory).where((f) => shaped(f, '.json'))) {
    if (keep.contains(p.basenameWithoutExtension(record.path)) ||
        !_expired(record, stamp)) {
      continue;
    }
    record.deleteSync();
    final shot = File(p.setExtension(record.path, '.png'));
    if (shot.existsSync()) shot.deleteSync();
    removed++;
  }
  for (final file in _files(directory)) {
    final name = p.basename(file.path);
    final stray =
        shaped(file, '.png') &&
        !File(p.setExtension(file.path, '.json')).existsSync();
    if (stray || (name.startsWith('.') && name.endsWith('.tmp'))) {
      file.deleteSync();
    }
  }
  if (removed > 0) {
    log.info(
      'capture: pruned $removed spent permission requests from $directory',
    );
  }
  return removed;
}
