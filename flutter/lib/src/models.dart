/// What Draft Studio's server says about a draft.
library;

import 'package:draft_studio/src/edits.dart';
import 'package:draft_studio/src/phone_items.dart' show phoneBy;
import 'package:flutter/foundation.dart';
import 'package:phone_claude/phone_claude.dart' show AnsweredBy;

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
    this.by,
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
          by: phoneBy(proposal['by']),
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

  /// Who on the phone wrote it; null for the PC.
  final AnsweredBy? by;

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
    by: by,
  );

  /// As the server wants it back after an undo.
  Json toJson() => {
    'id': id,
    'rev': rev,
    'from': from,
    'to': to,
    'replacement': replacement,
    'missing': missing,
    'by': ?by?.name,
  };
}

/// A question and Claude's answer.
@immutable
class Ask {
  /// Creates the pair.
  const new({
    required this.span,
    required this.question,
    required this.answer,
    this.by,
  });

  /// The words the question was about.
  final String span;

  /// The owner's question.
  final String question;

  /// What Claude said.
  final String answer;

  /// Who on the phone answered; null for the PC.
  final AnsweredBy? by;
}

/// How far a draft is.
enum DraftPhase {
  /// Nobody has asked the server yet.
  unknown,

  /// The owner says what he needs.
  brief,

  /// Claude has questions before he writes.
  intake,

  /// There is a text.
  written;

  /// Reads the server's word.
  factory of(String word) => switch (word) {
    'brief' => brief,
    'intake' => intake,
    _ => written,
  };
}

/// What Claude wants to know before he writes.
@immutable
class Question {
  /// Creates the question.
  const new({required this.text, required this.answer, required this.round});

  /// Reads a list as the server sends it.
  static List<Question> listFrom(List<Object?> json) => [
    for (final item in json)
      if (item case {
        'q': final String text,
        'a': final String? answer,
        'round': final int round,
      })
        Question(text: text, answer: answer, round: round),
  ];

  /// The words.
  final String text;

  /// What the owner said; null while it is open.
  final String? answer;

  /// Counts the times that Claude asked.
  final int round;
}

/// A draft in the list.
@immutable
class DraftItem {
  /// Creates the line.
  const new({
    required this.id,
    required this.key,
    required this.isMail,
    required this.title,
    required this.updated,
    this.lang = '',
    this.preview = '',
  });

  /// Reads what the server says; throws a [FormatException] on any other
  /// thing.
  factory fromJson(Object? json) {
    if (json case {
      'id': final String id,
      'kind': final String kind,
      'subject': final String subject,
      'brief': final String brief,
      'updated': final num seconds,
    }) {
      final names = [subject, json['preview'], brief]
          .whereType<String>()
          .map((name) => name.trim().split('\n').first)
          .where((name) => name.isNotEmpty);
      return DraftItem(
        id: id,
        key: switch (json['key']) {
          final String key => key,
          _ => '',
        },
        isMail: kind == 'mail',
        title: names.firstOrNull ?? 'Empty draft',
        updated: DateTime.fromMillisecondsSinceEpoch((seconds * 1000).round()),
        lang: switch (json['lang']) {
          final String lang => lang,
          _ => '',
        },
        preview: switch (json['preview']) {
          final String words => words,
          _ => '',
        },
      );
    }
    throw const FormatException('not a draft');
  }

  /// The draft's id.
  final String id;

  /// The name that an app gave it, if one did.
  final String key;

  /// Whether it is a mail.
  final bool isMail;

  /// Its first words.
  final String title;

  /// When it last changed.
  final DateTime updated;

  /// Language tag of its text; empty before anybody chose one.
  final String lang;

  /// The start of its text.
  final String preview;

  /// What opens it.
  DraftSeed get seed => DraftSeed.listed(id: id, isMail: isMail);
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
    required this.holds,
    required this.json,
    required this.id,
    required this.version,
    required this.to,
    required this.subject,
    required this.lang,
    required this.phase,
    required this.brief,
    required this.intake,
    required this.asks,
    required this.body,
    required this.approved,
    required this.proposals,
    required this.kind,
    required this.toAuthor,
    required this.subjectAuthor,
    required this.gone,
  });

  /// Reads the server's answer; throws a [FormatException] on any other thing.
  factory fromJson(Object? json) {
    if (json case {
      'meta': {
        'id': final String id,
        'version': final int version,
        'to': final String to,
        'subject': final String subject,
        'lang': final String lang,
        'phase': final String phase,
        'brief': final String brief,
        'intake': final List<Object?> intake,
        'asks': final List<Object?> asks,
      },
      'text': final String text,
      'claude': final List<Object?> claude,
      'approved': final bool approved,
      'proposals': final List<Object?> proposals,
    }) {
      final meta = json['meta']! as Map;
      String word(Object? value) => value is String ? value : '';
      return DraftState._(
        json: json,
        kind: word(meta['kind']),
        toAuthor: word(meta['toAuthor']),
        subjectAuthor: word(meta['subjectAuthor']),
        gone: {
          if (json['gone'] case final Map<Object?, Object?> gone)
            for (final MapEntry(:key, :value) in gone.entries)
              if (int.tryParse('$key') case final id? when value is String)
                id: value,
        },
        holds: switch (json['holds']) {
          final List<Object?> holds => [...holds.whereType<String>()],
          _ => const [],
        },
        id: id,
        version: version,
        to: to,
        subject: subject,
        lang: lang,
        phase: DraftPhase.of(phase),
        brief: brief,
        intake: Question.listFrom(intake),
        asks: [
          for (final ask in asks)
            if (ask case {
              'span': final String span,
              'question': final String question,
              'answer': final String answer,
            })
              Ask(
                span: span,
                question: question,
                answer: answer,
                by: phoneBy((ask as Map)['by']),
              ),
        ],
        body: Tinted(text, readRanges(claude)),
        approved: approved,
        proposals: Proposal.listFrom(proposals),
      );
    }
    throw const FormatException('not a draft');
  }

  /// Who on the phone wrote the first text, while it is as he wrote it.
  AnsweredBy? get startedBy => switch (json) {
    {'meta': {'by': final Object? by}} => phoneBy(by),
    _ => null,
  };

  /// The answers that wait for the owner. Only a draft just opened says so.
  final List<String> holds;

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

  /// Language tag, such as `pl`; empty before anybody chose one.
  final String lang;

  /// How far it is.
  final DraftPhase phase;

  /// What the owner needs.
  final String brief;

  /// Claude's questions about the brief, oldest first.
  final List<Question> intake;

  /// The owner's questions, oldest first.
  final List<Ask> asks;

  /// The text, with Claude's stretches.
  final Tinted body;

  /// Whether the owner approved this very text.
  final bool approved;

  /// The changes that wait for the owner, in the order of the text.
  final List<Proposal> proposals;

  /// `mail` or `text`; empty when the server does not say.
  final String kind;

  /// Who wrote [to]: `you` or `claude`; empty when the server does not say.
  final String toAuthor;

  /// Who wrote [subject], like [toAuthor].
  final String subjectAuthor;

  /// Proposals that are no more: `stale`, `accepted` or `rejected`, by number.
  final Map<int, String> gone;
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
  }) : id = null;

  /// Names a draft of the list: its words are on the server.
  const new listed({required String this.id, required this.isMail})
    : key = '',
      text = '',
      to = '',
      subject = '',
      lang = '',
      brief = '';

  /// The server's name for a draft of the list; null for one of an app.
  final String? id;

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

  /// Where the copy on this device is.
  String get place => switch (id) {
    null => placeOf(key),
    final id => 'draft_studio.#$id',
  };

  /// Where the copy of an app's draft [key] is.
  static String placeOf(String key) => 'draft_studio.$key';

  /// The body of `POST /api/open`.
  Json toJson() => id != null
      ? {'id': id}
      : {
          'key': key,
          'kind': isMail ? 'mail' : 'text',
          'to': to,
          'subject': subject,
          'lang': lang,
          'brief': brief,
          'text': text,
        };
}

/// Where words that Claude wrote went.
enum Outcome {
  /// It waits as a proposal.
  proposed,

  /// It is here, but a picture is missing in it: it could not be taken, or
  /// Claude named one that there is not.
  partial,

  /// Claude would change nothing.
  unchanged,

  /// An edit came first.
  dropped,

  /// It waits for a permission.
  held;

  /// Reads the server's answer.
  factory of(Object? json) => switch (json) {
    {'held': _} => held,
    {'outcome': 'stale' || 'gone' || 'overlap'} => dropped,
    {'partial': true} ||
    {'stripped': [_, ...]} ||
    {'dropped': [_, ...]} => partial,
    {'proposal': int()} => proposed,
    _ => unchanged,
  };
}
