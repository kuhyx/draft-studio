/// The JSON form of a Claude call: what the server writes and the detached
/// runner reads.
library;

import 'package:draft_studio_server/src/claude.dart';
import 'package:draft_studio_server/src/json.dart';

/// [ctx] as plain JSON.
Json ctxToJson(Context ctx) => {
  'kind': ctx.kind,
  'lang': ctx.lang,
  'brief': ctx.brief,
  'intake': ctx.intake,
  'text': ctx.text,
  'subject': ctx.subject,
  'sel': switch (ctx.sel) {
    (final start, final end) => [start, end],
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
    [final int start, final int end] => (start, end),
    _ => null,
  },
  instruction: raw['instruction'] as String? ?? '',
  previous: raw['previous'] as String? ?? '',
  extra: raw['extra'] as Json? ?? const {},
  assets: (raw['assets'] as List? ?? const []).cast(),
);
