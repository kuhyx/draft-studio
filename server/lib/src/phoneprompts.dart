/// What Claude on the phone, and the phone's small model, are told when this PC
/// is out of reach. The server does not use it: `tool/phone_sources.dart`
/// copies it into the `flutter/` package, next to the rules it shares with the
/// PC (`promptbase.dart`).
library;

import 'package:draft_studio_server/src/promptbase.dart';

/// The system prompt for Claude on the phone: the PC's, without screenshots.
const phoneSystem = '$promptRules$_noScreenshots$promptEnding';

const _noScreenshots = '''
- Screenshots need the author's PC: you cannot take one here. Never write a marker,
  a placeholder or a note about a missing screenshot into the text; do the rest of the
  task. Where the schema has `needs_pc`, set it to true when the author asks for a
  screenshot, else to false.
''';

/// The prompt for Claude on the phone, worded like the PC's.
String phonePrompt(String task, Context ctx) =>
    'Task: $task\n\n${ctx.render()}';

const Map<String, Object?> _needsPc = {
  'type': 'boolean',
  'description': 'true: the author asks for a screenshot, which needs his PC',
};

/// A first draft written on the phone.
const Map<String, Object?> phoneDraftSchema = {
  'type': 'object',
  'properties': {
    'text': {'type': 'string'},
    'subject': {
      'type': 'string',
      'description': 'mail subject; empty for a text draft',
    },
    'needs_pc': _needsPc,
  },
  'required': ['text', 'subject', 'needs_pc'],
  'additionalProperties': false,
};

/// New text for the marked span, written on the phone.
const Map<String, Object?> phoneRewriteSchema = {
  'type': 'object',
  'properties': {
    'replacement': {'type': 'string'},
    'needs_pc': _needsPc,
  },
  'required': ['replacement', 'needs_pc'],
  'additionalProperties': false,
};

/// The system prompt for the small model.
const localSystem =
    'You help the author write a text. Answer only with the JSON asked for. '
    "Write in the draft's language. Work only on the text between $selOpen "
    'and $selClose, and never repeat those marks. Use only facts the author '
    'gave. Keep his image lines; add no images, links or notes. Set '
    '`needs_pc` to true only when he asks for a screenshot.';

/// How much of each part the small model reads, in UTF-16 units: with
/// [localSystem] and a task under 1500 tokens in all, at three units a token.
const _briefRoom = 700;
const _answersRoom = 600;
const _wordsRoom = 400;
const _besideRoom = 300;

/// The longest text the small model works on: the marked span with its pending
/// replacement, or the whole draft when nothing is marked.
const localRoom = 1200;

/// Whether the small model can do the work of [ctx] without a cut in the text
/// it must work on. If not, say so and wait for Claude: a cut span would lose
/// kuhy's words.
bool localFits(Context ctx) {
  final marked = switch (ctx.sel) {
    (final start, final end) => end - start,
    null => ctx.text.length,
  };
  return marked + ctx.previous.length <= localRoom &&
      ctx.instruction.length <= _wordsRoom;
}

/// The prompt for the small model: the task, and of the context only what is
/// near the marked span. Ask only when [localFits].
String localPrompt(String task, Context ctx) {
  final answers = [for (final it in ctx.intake) '${it['q']} ${it['a']}']
      .join('\n');
  final draft = switch (ctx.sel) {
    (final start, final end) => [
      _tail(ctx.text.substring(0, start), _besideRoom),
      '$selOpen${ctx.text.substring(start, end)}$selClose',
      _head(ctx.text.substring(end), _besideRoom),
    ].join(),
    null => ctx.text,
  };
  return [
    'Task: $task',
    'Kind: ${ctx.kind}',
    if (ctx.lang.isNotEmpty) 'Language: ${ctx.lang}',
    if (ctx.brief.isNotEmpty) 'Brief:\n${_head(ctx.brief, _briefRoom)}',
    if (answers.isNotEmpty) 'Answers:\n${_tail(answers, _answersRoom)}',
    if (draft.isNotEmpty) 'Draft:\n$draft',
    if (ctx.previous.isNotEmpty) 'Your last version:\n${ctx.previous}',
    if (ctx.instruction.isNotEmpty) 'Instruction:\n${ctx.instruction}',
  ].join('\n\n');
}

bool _low(int unit) => unit & 0xFC00 == 0xDC00;

/// The first [room] units of [text]; never half a surrogate pair.
String _head(String text, int room) {
  if (text.length <= room) return text;
  final end = _low(text.codeUnitAt(room)) ? room - 1 : room;
  return '${text.substring(0, end)}…';
}

/// The last [room] units of [text]; never half a surrogate pair.
String _tail(String text, int room) {
  if (text.length <= room) return text;
  final from = text.length - room;
  return '…${text.substring(_low(text.codeUnitAt(from)) ? from + 1 : from)}';
}
