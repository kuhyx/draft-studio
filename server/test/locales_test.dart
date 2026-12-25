// Every locale carries the same tooltip keys, and every icon-only button has
// one. The files are the repo's, next to `server/`.

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

Map<String, String> _tips(File file) {
  final data = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  final raw = data['tips'];
  expect(raw, isA<Map<String, dynamic>>(), reason: '${file.path}: no tips');
  return (raw as Map<String, dynamic>).cast<String, String>();
}

List<File> _files(String folder) => [
  ...Directory(folder).listSync(recursive: true).whereType<File>(),
];

/// The data-label keys of icon-only buttons, from the pages and the TypeScript
/// that builds buttons.
Set<String> _iconButtonLabels() {
  final keys = <String>{};
  for (final file in _files('../web/src')) {
    if (file.path.endsWith('.astro')) {
      final tags = RegExp(r'<(?:button|a)\b[^>]*>');
      for (final tag in tags.allMatches(file.readAsStringSync())) {
        final label = RegExp('data-label="([^"]+)"').firstMatch(tag[0]!);
        if (tag[0]!.contains('icon-btn') && label != null) keys.add(label[1]!);
      }
    } else if (file.path.endsWith('.ts') && !file.path.endsWith('.test.ts')) {
      final source = file.readAsStringSync();
      for (final pattern in [
        RegExp(r"iconButton\('[^']+', '([^']+)'"),
        RegExp(r"dataset\.label = '([^']+)'"),
      ]) {
        keys.addAll([for (final m in pattern.allMatches(source)) m[1]!]);
      }
    }
  }
  return keys;
}

void main() {
  final locales = [
    for (final file in _files('../locales'))
      if (file.path.endsWith('.json')) file,
  ];
  Map<String, String> english() => _tips(File(p.join('../locales/en.json')));

  test('every locale has the same tip keys', () {
    final want = {...english().keys};
    expect(want, isNotEmpty);
    for (final file in locales) {
      final tips = _tips(file);
      expect({...tips.keys}, want, reason: file.path);
      expect(
        tips.values.every((v) => v.trim().isNotEmpty),
        isTrue,
        reason: '${file.path}: empty tip',
      );
    }
  });

  test('every icon button has a short tip', () {
    final buttons = _iconButtonLabels()
      ..removeAll({'instruction', 'kindMail', 'kindText'});
    expect(
      buttons,
      containsAll([
        'ask',
        'rewrite',
        'change',
        'acceptHunk',
        'rejectHunk',
        'delete',
        'restore',
      ]),
    );
    expect(buttons.difference({...english().keys}), isEmpty);
    for (final file in locales) {
      for (final MapEntry(:key, :value) in _tips(file).entries) {
        expect(
          value,
          matches(r'^[^\s.!?,;:]{1,20}$'),
          reason: '${file.path}: tip $key is not one word',
        );
      }
    }
  });
}
