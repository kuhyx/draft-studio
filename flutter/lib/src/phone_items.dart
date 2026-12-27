/// What the phone wrote and the server does not have yet.
library;

import 'package:draft_studio/src/edits.dart';
import 'package:draft_studio/src/models.dart';
import 'package:flutter/foundation.dart';
import 'package:phone_claude/phone_claude.dart' show AnsweredBy;

/// Who the word [by] names; null for the PC.
AnsweredBy? phoneBy(Object? by) => switch (by) {
  'phoneClaude' => AnsweredBy.phoneClaude,
  'phoneModel' => AnsweredBy.phoneModel,
  _ => null,
};

/// An answer or a change that the phone made.
@immutable
class PhoneItem {
  /// A question about a span of [text], and its answer.
  const new ask({
    required this.job,
    required this.by,
    required this.text,
    required this.from,
    required this.to,
    required this.words,
    required this.answer,
  }) : number = 0,
       previous = '',
       revises = const [];

  /// Other words for a span of [text], under the local id [number].
  const new proposal({
    required this.job,
    required this.by,
    required this.text,
    required this.from,
    required this.to,
    required this.words,
    required this.answer,
    required this.number,
    this.previous = '',
    this.revises = const [],
  });

  /// Reads what [toJson] wrote; null for any other thing.
  static PhoneItem? read(Object? json) {
    if (json case {
      'job': final String job,
      'by': final String by,
      'text': final String text,
      'from': final int from,
      'to': final int to,
      'words': final String words,
      'answer': final String answer,
      'n': final int number,
    }) {
      final who = phoneBy(by);
      if (who == null) return null;
      if (number == 0) {
        return PhoneItem.ask(
          job: job,
          by: who,
          text: text,
          from: from,
          to: to,
          words: words,
          answer: answer,
        );
      }
      return PhoneItem.proposal(
        job: job,
        by: who,
        text: text,
        from: from,
        to: to,
        words: words,
        answer: answer,
        number: number,
        previous: json['previous'] as String? ?? '',
        revises: [...(json['revises'] as List? ?? const []).whereType<int>()],
      );
    }
    return null;
  }

  /// The ULID of the request: the server takes it once.
  final String job;

  /// Who answered.
  final AnsweredBy by;

  /// The text it was asked on.
  final String text;

  /// Start of the span in [text].
  final int from;

  /// End of the span in [text].
  final int to;

  /// The owner's question, or his instruction.
  final String words;

  /// The answer, or the replacement.
  final String answer;

  /// The local id of a proposal, below zero; 0 for a question.
  final int number;

  /// The pending replacement that it revised.
  final String previous;

  /// The server's proposals that it takes the place of.
  final List<int> revises;

  /// Whether it is a change to the text.
  bool get isProposal => number < 0;

  /// Where its span lies in [body]; null when an edit touched it.
  Range? spanIn(String body) => carrySpan((from, to), diffChars(text, body));

  /// As the device keeps it.
  Json toJson() => {
    'job': job,
    'by': by.name,
    'text': text,
    'from': from,
    'to': to,
    'words': words,
    'answer': answer,
    'n': number,
    if (previous.isNotEmpty) 'previous': previous,
    if (revises.isNotEmpty) 'revises': revises,
  };
}

/// A start that the phone made: the brief, its questions and the first text.
@immutable
class PhoneStart {
  /// Creates it.
  const new({
    required this.job,
    required this.by,
    required this.brief,
    required this.intake,
    required this.lang,
    this.subject = '',
    this.text = '',
    this.sent,
  });

  /// Reads what [toJson] wrote; null for any other thing.
  static PhoneStart? read(Object? json) {
    if (json case {
      'job': final String job,
      'by': final String by,
      'brief': final String brief,
      'intake': final List<Object?> intake,
      'lang': final String lang,
      'subject': final String subject,
      'text': final String text,
    }) {
      final who = phoneBy(by);
      if (who == null) return null;
      return PhoneStart(
        job: job,
        by: who,
        brief: brief,
        intake: [
          for (final item in intake)
            if (item is Map) item.cast<String, Object?>(),
        ],
        lang: lang,
        subject: subject,
        text: text,
        sent: json['sent'] as String?,
      );
    }
    return null;
  }

  /// The ULID of the last request.
  final String job;

  /// Who answered last.
  final AnsweredBy by;

  /// What the owner needs.
  final String brief;

  /// The questions, each `{q, a, round}`.
  final List<Json> intake;

  /// The language tag.
  final String lang;

  /// The mail subject of the first text.
  final String subject;

  /// The first text; empty while questions are open.
  final String text;

  /// The text as it first went to the server; null before that.
  final String? sent;

  /// The same start, on its way with [words].
  PhoneStart sending(String? words) => PhoneStart(
    job: job,
    by: by,
    brief: brief,
    intake: intake,
    lang: lang,
    subject: subject,
    text: text,
    sent: words,
  );

  /// As the device keeps it.
  Json toJson() => {
    'job': job,
    'by': by.name,
    'brief': brief,
    'intake': intake,
    'lang': lang,
    'subject': subject,
    'text': text,
    'sent': ?sent,
  };
}

/// A job that went to the PC and whose end nobody saw: the PC may still do
/// it, so the phone must not.
@immutable
class Begun {
  /// Creates the mark; for a start, [kind] alone says which.
  const new({
    required this.kind,
    required this.at,
    this.text = '',
    this.from = 0,
    this.to = 0,
    this.words = '',
  });

  /// Reads what [toJson] wrote; null for any other thing.
  static Begun? read(Object? json) => switch (json) {
    {
      'kind': final String kind,
      'at': final int at,
      'text': final String text,
      'from': final int from,
      'to': final int to,
      'words': final String words,
    } =>
      Begun(
        kind: kind,
        at: DateTime.fromMillisecondsSinceEpoch(at),
        text: text,
        from: from,
        to: to,
        words: words,
      ),
    _ => null,
  };

  /// `ask`, `rewrite`, `brief` or `answers`.
  final String kind;

  /// When it went out.
  final DateTime at;

  /// The text it was about.
  final String text;

  /// Start of the span.
  final int from;

  /// End of the span.
  final int to;

  /// The question or instruction.
  final String words;

  /// Whether [other] asks for the same.
  bool isSame(Begun other) =>
      kind == other.kind &&
      text == other.text &&
      from == other.from &&
      to == other.to &&
      words == other.words;

  /// As the device keeps it.
  Json toJson() => {
    'kind': kind,
    'at': at.millisecondsSinceEpoch,
    'text': text,
    'from': from,
    'to': to,
    'words': words,
  };
}
