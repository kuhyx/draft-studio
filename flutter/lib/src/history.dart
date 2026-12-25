/// The rows of a draft's history, and the file that an export makes.
library;

import 'package:draft_studio/src/edits.dart';
import 'package:draft_studio/src/models.dart';
import 'package:flutter/foundation.dart';

/// One thing that happened to a draft: a saved text, or a question.
@immutable
class HistoryEntry {
  /// Creates the row.
  const new({
    required this.at,
    required this.type,
    this.number,
    this.body,
    this.question = '',
    this.answer = '',
  });

  /// Reads the server's history, oldest first.
  static List<HistoryEntry> listFrom(List<Object?> json) => [
    for (final item in json)
      if (item case {'ts': final num seconds, 'type': final String type})
        HistoryEntry(
          at: DateTime.fromMillisecondsSinceEpoch((seconds * 1000).round()),
          type: type,
          number: switch ((item as Map)['v']) {
            final int number => number,
            _ => null,
          },
          body: switch (item) {
            {'text': final String text} => Tinted(text, switch (item) {
              {'claude': final List<Object?> claude} => readRanges(claude),
              _ => const [],
            }),
            _ => null,
          },
          question: switch (item['question']) {
            final String words => words,
            _ => '',
          },
          answer: switch (item['answer']) {
            final String words => words,
            _ => '',
          },
        ),
  ];

  /// When it happened.
  final DateTime at;

  /// The server's word, such as `edit`, `ask` or `restore`.
  final String type;

  /// The version it made; null when it made none.
  final int? number;

  /// The text it saved; null for a row without one.
  final Tinted? body;

  /// What the owner asked.
  final String question;

  /// What Claude said.
  final String answer;
}

/// An exported draft: the file and the name the server gives it.
typedef ExportFile = ({String name, Uint8List bytes});

/// The file name in a `Content-Disposition` header: the UTF-8 one if there is
/// one, else the plain one, else `draft.pdf`.
String exportName(String? disposition) {
  final header = disposition ?? '';
  final wide = RegExp(
    r"filename\*=UTF-8''((?:%[0-9A-F]{2}|[^%;\s])+)\s*(?:;|$)",
    caseSensitive: false,
  ).firstMatch(header)?[1];
  if (wide != null) {
    try {
      return Uri.decodeComponent(wide);
    } on FormatException {
      // Not UTF-8: the plain name is still there.
    }
  }
  return RegExp('filename="([^"]+)"').firstMatch(header)?[1] ?? 'draft.pdf';
}
