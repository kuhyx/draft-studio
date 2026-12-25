/// Atomic files: a restart in the middle of a write leaves the old file or
/// the new one, never half.
library;

import 'dart:io';

import 'package:path/path.dart' as p;

/// Writes [text] next to [path] and renames it over: the rename commits.
///
/// With [sync] it outlives a power cut too (a journaled send must never be
/// forgotten): the file is flushed before the rename, the folder after it.
void writeText(String path, String text, {bool sync = false}) {
  final folder = p.dirname(path);
  final temp = File(p.join(folder, '.${p.basename(path)}.$pid.tmp'))
    ..writeAsStringSync(text, flush: sync)
    ..renameSync(path);
  // Dart cannot open a folder, so coreutils' `sync` does the fsync.
  if (sync) Process.runSync('sync', [p.dirname(temp.path)]);
}
