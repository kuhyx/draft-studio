/// The words every writer of the drafts is told, Claude on this PC and Claude
/// or the small model on the phone: the rules, the tasks, the draft's context.
///
/// One source (`tool/phone_sources.dart` copies it into the `flutter/`
/// package), so it imports nothing that needs `dart:io`. What only the PC can
/// do, the screenshots, is in `prompts.dart`.
library;

import 'package:draft_studio_server/src/errors.dart';

/// Stands before the selected span.
const selOpen = '[[[SEL]]]';

/// Stands behind the selected span.
const selClose = '[[[/SEL]]]';

/// After this many rounds of questions the draft is written anyway.
const maxIntakeRounds = 4;

/// The first rules of every call.
const promptRules = '''
You co-write text drafts with the author in a draft editor.
Rules:
- Reply only through the JSON schema you are given.
- Write in the draft's language (BCP 47 tag in the context). If the tag is empty, use the brief's language.
- When a span is marked with [[[SEL]]] ... [[[/SEL]]], work on that span only.
  A rewrite returns only the replacement for that span, without the markers,
  fitting seamlessly into the surrounding text and keeping the draft's tone.
- Never invent facts the author did not give; ask instead during intake.
- Never invent image links, image file names or image placeholders. You may
  link only the files listed under "Stored images", exactly as ![alt](assets/<name>);
  when none are listed, write no image link at all.
''';

/// The last rule of every call.
const promptEnding = '- The draft is markdown source.';

/// The task before a draft: ask what is missing.
const intakeTask =
    'Intake. Decide which questions you still need answered before writing '
    'a good first draft. Ask only what matters; return an empty list when '
    'the brief and answers are enough. Write the questions in the '
    "brief's language and detect that language.";

/// The task of the first draft.
const draftTask =
    'Write the first full draft as markdown. For a mail, also propose a '
    'subject line; for a text draft, return an empty subject.';

/// The task of a question.
const askTask =
    "Answer the author's question about the marked span. "
    'Do not rewrite the draft.';

/// The task of new text for the marked span of [ctx].
String rewriteTask(Context ctx) {
  final instructed = ctx.instruction.isNotEmpty;
  final how = instructed
      ? "following the author's comment (the instruction)"
      : 'to read better';
  return ctx.previous.isNotEmpty
      ? 'Revise your pending replacement for the marked span $how. '
            'Return only the new one.'
      : instructed
      ? 'Change the marked span following the instruction. '
            'Return only its replacement.'
      : 'Rewrite the marked span so it reads better. '
            'Return only its replacement.';
}

/// [text] with the selection markers around [start] to [end].
String markSpan(String text, int start, int end) {
  if (start < 0 || end < start || end > text.length) {
    throw ValueError('bad span $start..$end for length ${text.length}');
  }
  return text.replaceRange(
    start,
    end,
    '$selOpen${text.substring(start, end)}$selClose',
  );
}

/// Everything one Claude call sees.
final class Context {
  /// The context of one call.
  const new({
    required this.kind,
    required this.lang,
    required this.brief,
    required this.intake,
    required this.text,
    this.subject = '',
    this.sel,
    this.instruction = '',
    this.previous = '',
    this.extra = const {},
    this.assets = const [],
  });

  /// `mail` or `text`.
  final String kind;

  /// The language tag; '' lets Claude take the brief's.
  final String lang;

  /// What the draft is about.
  final String brief;

  /// The answered questions, each `{"q", "a"}`.
  final List<Map<String, Object?>> intake;

  /// The whole current draft.
  final String text;

  /// The subject of a mail.
  final String subject;

  /// The marked span of [text].
  final (int, int)? sel;

  /// What kuhy asks or wants changed.
  final String instruction;

  /// The pending replacement for the span that [instruction] comments on.
  final String previous;

  /// More fields for the call's file; not part of the prompt.
  final Map<String, Object?> extra;

  /// The files in the draft's `assets/`: the only images Claude may link.
  final List<String> assets;

  /// The prompt body: labelled sections, the draft last.
  String render() {
    final qa = [for (final it in intake) 'Q: ${it['q']}\nA: ${it['a']}'];
    final draft = switch (sel) {
      (final start, final end) => markSpan(text, start, end),
      null => text,
    };
    final images = assets.isEmpty
        ? '(none: write no image links)'
        : [for (final name in assets) '![](assets/$name)'].join('\n');
    return [
      'Draft kind: $kind',
      'Draft language tag: ${lang.isEmpty ? '(detect from brief)' : lang}',
      'Brief:\n$brief',
      'Intake answers:\n${qa.isEmpty ? '(none)' : qa.join('\n')}',
      if (kind == 'mail') 'Mail subject: $subject',
      'Stored images:\n$images',
      'Current draft:\n${draft.isEmpty ? '(none yet)' : draft}',
      if (previous.isNotEmpty)
        'Your pending replacement for the marked span:\n$previous',
      if (instruction.isNotEmpty) 'Instruction:\n$instruction',
    ].join('\n\n');
  }
}

/// The questions before a draft.
const Map<String, Object?> intakeSchema = {
  'type': 'object',
  'properties': {
    'lang': {
      'type': 'string',
      'description': "BCP 47 tag of the brief's language, e.g. en, pl",
    },
    'questions': {
      'type': 'array',
      'items': {'type': 'string'},
    },
  },
  'required': ['lang', 'questions'],
  'additionalProperties': false,
};

/// An answer to a question.
const Map<String, Object?> askSchema = {
  'type': 'object',
  'properties': {
    'answer': {'type': 'string'},
  },
  'required': ['answer'],
  'additionalProperties': false,
};
