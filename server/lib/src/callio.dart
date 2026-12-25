/// The JSON form of a Claude call: what the server writes and the detached
/// runner reads.
library;

import 'dart:math';

import 'package:draft_studio_server/src/claude.dart';
import 'package:draft_studio_server/src/json.dart';

// `sel` is stored in code points, as the Python server wrote it, so that a call
// in flight when one server replaces the other marks the same words. In memory
// it counts UTF-16 units.
int _points(String text, int units) =>
    text.substring(0, min(units, text.length)).runes.length;

int _units(String text, int points) =>
    String.fromCharCodes(text.runes.take(points)).length;

/// [ctx] as plain JSON.
Json ctxToJson(Context ctx) => {
  'kind': ctx.kind,
  'lang': ctx.lang,
  'brief': ctx.brief,
  'intake': ctx.intake,
  'text': ctx.text,
  'subject': ctx.subject,
  'sel': switch (ctx.sel) {
    (final start, final end) => [
      _points(ctx.text, start),
      _points(ctx.text, end),
    ],
    null => null,
  },
  'instruction': ctx.instruction,
  'previous': ctx.previous,
  'extra': ctx.extra,
  'assets': ctx.assets,
};

/// The context back from its JSON.
Context ctxFromJson(Json raw) => Context(
  kind: raw['kind']! as String,
  lang: raw['lang']! as String,
  brief: raw['brief']! as String,
  intake: (raw['intake']! as List).cast(),
  text: raw['text']! as String,
  subject: raw['subject'] as String? ?? '',
  sel: switch (raw['sel']) {
    [final int start, final int end] => (
      _units(raw['text']! as String, start),
      _units(raw['text']! as String, end),
    ),
    _ => null,
  },
  instruction: raw['instruction'] as String? ?? '',
  previous: raw['previous'] as String? ?? '',
  extra: raw['extra'] as Json? ?? const {},
  assets: (raw['assets'] as List? ?? const []).cast(),
);
