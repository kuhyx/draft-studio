/// A question that the phone has and has not answered yet.
library;

import 'package:draft_studio/src/models.dart';
import 'package:flutter/foundation.dart';

/// Kept on the device before the phone is asked, so that the answer is not
/// lost with the screen or the app: asked again under the same [job], the
/// phone joins the run it has.
@immutable
class Pending {
  /// Creates it.
  const new({
    required this.kind,
    required this.job,
    required this.text,
    this.next = '',
    this.from = 0,
    this.to = 0,
    this.words = '',
    this.previous = '',
    this.revises = const [],
    this.answers = const [],
  });

  /// Reads what [toJson] wrote; null for any other thing.
  static Pending? read(Object? json) => switch (json) {
    {
      'kind': final String kind,
      'job': final String job,
      'text': final String text,
      'next': final String next,
      'from': final int from,
      'to': final int to,
      'words': final String words,
      'previous': final String previous,
      'revises': final List<Object?> revises,
      'answers': final List<Object?> answers,
    } =>
      Pending(
        kind: kind,
        job: job,
        text: text,
        next: next,
        from: from,
        to: to,
        words: words,
        previous: previous,
        revises: [...revises.whereType<int>()],
        answers: [...answers.whereType<String>()],
      ),
    _ => null,
  };

  /// `ask`, `rewrite`, `brief` or `answers`.
  final String kind;

  /// The ULID of the request.
  final String job;

  /// The ULID of the second request of a start: the first text.
  final String next;

  /// The text when it was asked.
  final String text;

  /// Start of the span.
  final int from;

  /// End of the span.
  final int to;

  /// The question, the instruction, or what the owner needs.
  final String words;

  /// What the change to take the place of said.
  final String previous;

  /// The proposals to take the place of.
  final List<int> revises;

  /// The owner's answers to the open questions.
  final List<String> answers;

  /// As the device keeps it.
  Json toJson() => {
    'kind': kind,
    'job': job,
    'text': text,
    'next': next,
    'from': from,
    'to': to,
    'words': words,
    'previous': previous,
    'revises': revises,
    'answers': answers,
  };
}
