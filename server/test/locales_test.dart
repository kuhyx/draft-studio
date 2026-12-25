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

/// The arguments of every `LineButton(...)` call in [source].
Iterable<String> _lineButtons(String source) sync* {
  for (final call in RegExp(r'LineButton\(').allMatches(source)) {
    var depth = 1;
    var end = call.end;
    while (depth > 0) {
      if (source[end] == '(') depth++;
      if (source[end] == ')') depth--;
      end++;
    }
    yield source.substring(call.end, end - 1);
  }
}

/// The label keys of the icon-only buttons of the page (`LineButton`).
Set<String> _iconButtonLabels() => {
  for (final file in _files('../app/lib'))
    if (file.path.endsWith('.dart'))
      for (final button in _lineButtons(file.readAsStringSync()))
        if (RegExp(r'\blabel: ([^,]+),').firstMatch(button) case final label?)
          // A label picked by a condition names both keys after the `?`.
          for (final key in RegExp(
            "'([^']+)'",
          ).allMatches(label[1]!.split(' ? ').last))
            key[1]!,
};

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
    final buttons = _iconButtonLabels();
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
