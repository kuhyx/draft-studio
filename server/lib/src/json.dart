/// JSON objects, and files that are never half written.
library;

import 'dart:convert';
import 'dart:io';

import 'package:draft_studio_server/src/atomic.dart';

/// A JSON object.
typedef Json = Map<String, Object?>;

/// Python's truth of a JSON value: what a flag from outside counts as.
bool truthy(Object? value) => switch (value) {
  null || false || 0 || '' => false,
  List(isEmpty: true) || Map(isEmpty: true) => false,
  _ => true,
};

/// The JSON object [text] holds; a [FormatException] for anything else.
Json jsonObject(String text) => switch (jsonDecode(text)) {
  final Json object => object,
  _ => throw const FormatException('not a JSON object'),
};

/// [value] on one line, spaced like Python's `json.dumps`, which wrote the
/// data folder before and whose lines the job and history files keep.
String encode(Object? value) => switch (value) {
  Map() => '{${value.entries.map(_member).join(', ')}}',
  List() => '[${value.map(encode).join(', ')}]',
  _ => jsonEncode(value),
};

String _member(MapEntry<Object?, Object?> entry) =>
    '${jsonEncode('${entry.key}')}: ${encode(entry.value)}';

/// [value] as the draft folders keep it: one space per level.
String encodePretty(Object? value) =>
    const JsonEncoder.withIndent(' ').convert(value);

/// [value] in the file [path], in one step.
void writeJson(String path, Object? value) => writeText(path, encode(value));

/// What the file [path] holds; null when there is none.
Object? readJson(String path) {
  final file = File(path);
  return file.existsSync() ? jsonDecode(file.readAsStringSync()) : null;
}
