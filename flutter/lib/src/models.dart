/// What Draft Studio's server says about a draft.
library;

import 'package:draft_studio/src/edits.dart';
import 'package:flutter/foundation.dart';

/// A JSON object.
typedef Json = Map<String, Object?>;

/// Reads a list of `[from, to]` pairs.
List<Range> readRanges(List<Object?> json) => [
  for (final item in json)
    if (item case [final int from, final int to]) (from, to),
];

/// A change that Claude proposes and the owner has not decided on.
@immutable
class Proposal {
  /// Creates the proposal.
  const new({
    required this.id,
    required this.rev,
    required this.from,
    required this.to,
    required this.replacement,
    this.missing = const [],
  });

  /// Reads a list as the server sends it.
  static List<Proposal> listFrom(List<Object?> json) => [
    for (final proposal in json)
      if (proposal case {
        'id': final int id,
        'rev': final int rev,
        'from': final int from,
        'to': final int to,
        'replacement': final String replacement,
      })
        Proposal(
          id: id,
          rev: rev,
          from: from,
          to: to,
          replacement: replacement,
          missing: switch (proposal['missing']) {
            final List<Object?> keys => keys.whereType<String>().toList(),
            _ => const [],
          },
        ),
  ];

  /// Its number in the draft.
  final int id;

  /// Moves when the server changes it.
  final int rev;

  /// Start of the text it replaces.
  final int from;

  /// End of the text it replaces.
  final int to;

  /// What Claude would write there.
  final String replacement;

  /// The screenshots that Claude wanted and did not get.
  final List<String> missing;

  /// The stretch it replaces.
  Range get span => (from, to);

  /// The same change, elsewhere in the text.
  Proposal at(Range span) => Proposal(
    id: id,
    rev: rev,
    from: span.$1,
    to: span.$2,
    replacement: replacement,
    missing: missing,
  );

  /// As the server wants it back after an undo.
  Json toJson() => {
    'id': id,
    'rev': rev,
    'from': from,
    'to': to,
    'replacement': replacement,
    'missing': missing,
  };
}

/// A question and Claude's answer.
@immutable
class Ask {
  /// Creates the pair.
  const new({required this.span, required this.question, required this.answer});

  /// The words the question was about.
  final String span;

  /// The owner's question.
  final String question;

  /// What Claude said.
  final String answer;
}

/// A text that the draft once had.
@immutable
class Version {
  /// Creates the version.
  const new({required this.number, required this.at, required this.body});

  /// Reads the texts out of the server's history, oldest first.
  static List<Version> listFrom(List<Object?> json) => [
    for (final item in json)
      if (item case {
        'v': final int number,
        'ts': final num seconds,
        'text': final String text,
        'claude': final List<Object?> claude,
      })
        Version(
          number: number,
          at: DateTime.fromMillisecondsSinceEpoch((seconds * 1000).round()),
          body: Tinted(text, readRanges(claude)),
        ),
  ];

  /// Counts the saves.
  final int number;

  /// When it was saved.
  final DateTime at;

  /// The text, with Claude's stretches.
  final Tinted body;
}

/// A draft as the server holds it.
@immutable
class DraftState {
  const new _({
    required this.json,
    required this.id,
    required this.version,
    required this.to,
    required this.subject,
    required this.asks,
    required this.body,
    required this.approved,
    required this.proposals,
  });

  /// Reads the server's answer; throws a [FormatException] on any other thing.
  factory fromJson(Object? json) {
    if (json case {
      'meta': {
        'id': final String id,
        'version': final int version,
        'to': final String to,
        'subject': final String subject,
        'asks': final List<Object?> asks,
      },
      'text': final String text,
      'claude': final List<Object?> claude,
      'approved': final bool approved,
      'proposals': final List<Object?> proposals,
    }) {
      return DraftState._(
        json: json,
        id: id,
        version: version,
        to: to,
        subject: subject,
        asks: [
          for (final ask in asks)
            if (ask case {
              'span': final String span,
              'question': final String question,
              'answer': final String answer,
            })
              Ask(span: span, question: question, answer: answer),
        ],
        body: Tinted(text, readRanges(claude)),
        approved: approved,
        proposals: Proposal.listFrom(proposals),
      );
    }
    throw const FormatException('not a draft');
  }

  /// The answer as it came, for the copy on this device.
  final Object? json;

  /// The draft's id.
  final String id;

  /// Counts the saves.
  final int version;

  /// The recipient of a mail.
  final String to;

  /// The subject of a mail.
  final String subject;

  /// All questions, oldest first.
  final List<Ask> asks;

  /// The text, with Claude's stretches.
  final Tinted body;

  /// Whether the owner approved this very text.
  final bool approved;

  /// The changes that wait for the owner, in the order of the text.
  final List<Proposal> proposals;
}

/// What an app brings along to open one of its drafts.
@immutable
class DraftSeed {
  /// Creates the seed.
  const new({
    required this.key,
    required this.text,
    this.isMail = true,
    this.to = '',
    this.subject = '',
    this.lang = '',
    this.brief = '',
  });

  /// `<app>/<draft>`: names the draft for ever.
  final String key;

  /// The text of the first version. Later ones on the server win.
  final String text;

  /// Whether it is a mail; if not, a text without recipient.
  final bool isMail;

  /// The recipient of a mail.
  final String to;

  /// The subject of a mail.
  final String subject;

  /// Language tag, such as `pl`.
  final String lang;

  /// What the text is for: Claude answers from it.
  final String brief;

  /// The body of `POST /api/open`.
  Json toJson() => {
    'key': key,
    'kind': isMail ? 'mail' : 'text',
    'to': to,
    'subject': subject,
    'lang': lang,
    'brief': brief,
    'text': text,
  };
}
