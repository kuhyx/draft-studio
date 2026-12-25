/// The prompt the visitor carries to a chatbot of his own, and the reading of
/// the pasted reply. The server's system prompt and schemas are reused; the
/// CLI's `--json-schema` becomes a last section.
library;

// The server package has no public library; the demo shares its pure modules.
// ignore_for_file: implementation_imports

import 'dart:convert';

import 'package:draft_studio_server/src/claude.dart' show Context;
import 'package:draft_studio_server/src/prompts.dart';

/// One kind of model call.
enum SiteCall {
  /// What to ask before writing.
  intake,

  /// The first text.
  draft,

  /// A question about a span.
  ask,

  /// Other words for a span.
  rewrite,
}

/// The task line of [call]; the same words as the server's `claude.dart`.
String taskFor(SiteCall call, Context c) {
  final how = c.instruction.isNotEmpty
      ? "following the author's comment (the instruction)"
      : 'to read better';
  return switch (call) {
    SiteCall.intake =>
      'Intake. Decide which questions you still need answered before writing '
          'a good first draft. Ask only what matters; return an empty list '
          'when the brief and answers are enough. Write the questions in the '
          "brief's language and detect that language.",
    SiteCall.draft =>
      'Write the first full draft as markdown. For a mail, also propose a '
          'subject line; for a text draft, return an empty subject.',
    SiteCall.ask =>
      "Answer the author's question about the marked span. "
          'Do not rewrite the draft.',
    SiteCall.rewrite when c.previous.isNotEmpty =>
      'Revise your pending replacement for the marked span $how. '
          'Return only the new one.',
    SiteCall.rewrite when c.instruction.isNotEmpty =>
      'Change the marked span following the instruction. '
          'Return only its replacement.',
    SiteCall.rewrite =>
      'Rewrite the marked span so it reads better. '
          'Return only its replacement.',
  };
}

/// Everything in one message: system prompt, task with context, answer schema.
String fullPrompt(SiteCall call, Context c) {
  final schema = switch (call) {
    SiteCall.intake => intakeSchema,
    SiteCall.draft => draftSchema,
    SiteCall.ask => askSchema,
    SiteCall.rewrite => rewriteSchema,
  };
  const last =
      'Reply with one JSON object matching this JSON schema, and nothing else:';
  return [
    systemPrompt,
    'Task: ${taskFor(call, c)}\n\n${c.render()}',
    '$last\n${jsonEncode(schema)}',
  ].join('\n\n');
}

/// The JSON object in a reply: bare, fenced or with words around it.
Map<String, Object?> _object(String reply) {
  final trimmed = reply.trim();
  final fenced = RegExp(r'```(?:json)?[ \t]*\n([\s\S]*)\n[ \t]*```')
      .firstMatch(trimmed)?[1];
  final open = trimmed.indexOf('{');
  final close = trimmed.lastIndexOf('}');
  for (final text in [
    trimmed,
    ?fenced,
    if (open >= 0 && close > open) trimmed.substring(open, close + 1),
  ]) {
    try {
      if (jsonDecode(text) case final Map<String, Object?> object) {
        return object;
      }
    } on FormatException {
      // The next spelling may parse.
    }
  }
  throw const FormatException('no JSON object');
}

/// The fields of [call]'s answer in [reply]; a [FormatException] when one is
/// missing.
Map<String, Object?> parseReply(SiteCall call, String reply) {
  final o = _object(reply);
  String string(String key) => switch (o[key]) {
    final String value => value,
    _ => throw FormatException('missing string $key'),
  };
  switch (call) {
    case SiteCall.intake:
      final questions = o['questions'];
      if (questions is! List || !questions.every((q) => q is String)) {
        throw const FormatException('questions');
      }
      return {'lang': string('lang'), 'questions': questions};
    case SiteCall.draft:
      return {'text': string('text'), 'subject': string('subject')};
    case SiteCall.ask:
      return {'answer': string('answer')};
    case SiteCall.rewrite:
      return {'replacement': string('replacement')};
  }
}
