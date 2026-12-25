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
      // No lines to report is only right for a file with nothing to run.
      if (lines == null) {
        if (_hasCode(file)) {
          missed++;
          stdout.writeln('$file: not loaded by any test');
        }
        continue;
      }
      final gaps = [
        for (final MapEntry(:key, :value) in lines.entries)
          if (value == 0) key,
      ]..sort();
      missed += gaps.length;
      if (gaps.isNotEmpty) {
        stdout.writeln(
          '$file: ${lines.length - gaps.length}/${lines.length}, '
          'missed ${gaps.join(' ')}',
        );
      }
    }
    final all = hits.entries
        .where((file) => wanted.isEmpty || wanted.contains(file.key))
        .fold(0, (sum, file) => sum + file.value.length);
    stdout.writeln('missed $missed of $all lines');
    exitCode = failed != 0 || missed > 0 ? 1 : 0;
  } finally {
    out.deleteSync(recursive: true);
  }
}

/// Comments and string literals, which may look like code.
final _quiet = RegExp(
  r'//.*|/\*[\s\S]*?\*/|(?:\br)?(\x27{3}|"{3})[\s\S]*?\1|\br(["\x27])[^\n]*?\2'
  r'|(["\x27])(?:\\.|(?!\3)[^\\\n])*\3',
);

/// The start of a function body.
final _body = RegExp(r'=>|\)\s*(async\*?|sync\*)?\s*\{|\bget\s+\w+\s*\{');

/// Whether [file] holds anything a test could run. Tables, types and
/// interfaces do not, and coverage never lists them.
bool _hasCode(String file) =>
    _body.hasMatch(File(file).readAsStringSync().replaceAll(_quiet, "''"));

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
