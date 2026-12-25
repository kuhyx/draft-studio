/// Runs tests and prints the lines they miss.
///
/// `dart run tool/cover.dart test/x_test.dart lib/src/x.dart`: these tests,
/// these files. Without arguments: everything, and a file no test loads
/// counts as missed. Exits 1 when a line is missed or a test fails.
library;

import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> args) async {
  final tests = [...args.where((a) => a.startsWith('test'))];
  final wanted = {...args.where((a) => a.startsWith('lib'))};
  final out = Directory.systemTemp.createTempSync('cover');
  try {
    final run = await Process.start('dart', [
      'test',
      '--coverage=${out.path}',
      '--reporter=failures-only',
      ...tests,
    ], mode: ProcessStartMode.inheritStdio);
    final failed = await run.exitCode;
    final hits = _hits(out);
    if (tests.isEmpty) wanted.addAll(_sources());
    var missed = 0;
    for (final file in {...wanted.isEmpty ? hits.keys : wanted}) {
      final lines = hits[file];
      final gaps = [
        for (final MapEntry(:key, :value) in (lines ?? {}).entries)
          if (value == 0) key,
      ]..sort();
      missed += gaps.length;
      if (lines == null) {
        stdout.writeln('$file: not loaded by any test');
      } else if (gaps.isNotEmpty) {
        stdout.writeln(
          '$file: ${lines.length - gaps.length}/${lines.length}, '
          'missed ${gaps.join(' ')}',
        );
      }
    }
    final all = hits.values.fold(0, (sum, lines) => sum + lines.length);
    stdout.writeln('missed $missed of $all lines');
    exitCode = failed != 0 || missed > 0 ? 1 : 0;
  } finally {
    out.deleteSync(recursive: true);
  }
}

Iterable<String> _sources() =>
    Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .map((file) => file.path)
        .where((path) => path.endsWith('.dart'));

/// Line hits per file, summed over every test isolate.
Map<String, Map<int, int>> _hits(Directory folder) {
  const own = 'package:draft_studio_server/';
  final hits = <String, Map<int, int>>{};
  for (final file in folder.listSync(recursive: true).whereType<File>()) {
    final data = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    // A suite whose tests are all skipped (live) leaves a file with no list.
    for (final item in data['coverage'] as List<dynamic>? ?? const []) {
      final {'source': String source, 'hits': List<dynamic> pairs} =
          item as Map<String, dynamic>;
      if (!source.startsWith(own)) continue;
      final lines = hits['lib/${source.substring(own.length)}'] ??= {};
      for (var i = 0; i < pairs.length; i += 2) {
        final (line, count) = (pairs[i] as int, pairs[i + 1] as int);
        lines[line] = (lines[line] ?? 0) + count;
      }
    }
  }
  return hits;
}
