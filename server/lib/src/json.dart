/// JSON objects, and files that are never half written.
library;

import 'dart:convert';
import 'dart:io';

import 'package:draft_studio_server/src/atomic.dart';

/// A JSON object.
typedef Json = Map<String, Object?>;

/// [value] on one line.
String encode(Object? value) => jsonEncode(value);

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
