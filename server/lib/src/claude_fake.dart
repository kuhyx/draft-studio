/// The deterministic fake Claude (tests, headless E2E) and the adapter picker.
///
/// The picker lives here, not in `claude.dart`, so that file never imports its
/// fake.
library;

import 'package:draft_studio_server/src/claude.dart';
import 'package:draft_studio_server/src/env.dart';
import 'package:draft_studio_server/src/errors.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/translit.dart';

final _polish = RegExp(
  r'[ąćęłńóśźż]|(?<![\p{L}\p{N}_])(napisz|jest|dzień)(?![\p{L}\p{N}_])',
  caseSensitive: false,
  unicode: true,
);

/// What `[fakeimg]` links: the incident's shape, a screenshot nobody uploaded.
const fakeImage = 'TODO-cyberfolks-01-panel.png';
final _url = RegExp(r'''https?://[^\s<>()\[\]"'„”]+''');
final _quoted = RegExp('„([^”\n]+)”');
final _trailing = RegExp(r'[.,;:!?]+$');

/// The key of the one screenshot `[shot]` asks for.
const shotKey = 'shot-1';

final Map<String, String> _plain = {
  'ł': 'l',
  'Ł': 'l',
  for (final MapEntry(key: plain, value: folded) in asciiFolds.entries)
    for (final c in folded.split('')) c: plain,
};
final _marks = RegExp(r'\p{M}', unicode: true);

/// Case and diacritics folded, composed or not.
String fold(String text) => text
    .split('')
    .map((c) => _plain[c] ?? c)
    .join()
    .replaceAll(_marks, '')
    .toLowerCase();

/// What `[shot]` asks for: the first URL in [where] (else [also]), a click per
/// „quoted” text.
List<Json> shotRequest(String where, String also) {
  final found = _url.firstMatch(where) ?? _url.firstMatch(also);
  if (found == null) return [];
  final clicks = [for (final m in _quoted.allMatches(where)) m[1]!];
  return [
    {
      'key': shotKey,
      'url': found[0]!.replaceFirst(_trailing, ''),
      'steps': [
        for (final text in clicks) {'kind': 'click', 'text': text},
      ],
      'highlight': clicks.lastOrNull ?? '',
      'alt': clicks.lastOrNull ?? 'page',
    },
  ];
}

// `[walk]`: „X” w „Y” aims at X within Y; ⋮ w „Y” at the last button within Y
// (icon-only).
final _aimed = RegExp('(?:„([^”\n]+)”|(⋮))(?: w „([^”\n]+)”)?');

List<Json> _aims(String text) => [
  for (final m in _aimed.allMatches(text))
    {
      'text': m[1] ?? '',
      'role': m[1] == null ? 'button' : '',
      'within': m[3] ?? '',
      'nth': m[1] == null ? -1 : 0,
    },
];

/// What `[walk]` asks for, like the real Claude reading kuhy's guide and his
/// setup.
///
/// The instruction's first URL is the start (kuhy's setup page) and its aims
/// his setup clicks. Each span line with a URL is a fresh (logged-out) shot of
/// it; each line with aims is a shot framing its last aim, reached by clicking
/// the previous shot's frame (the first: the setup). Returns the span with a
/// marker line after each such line, and the captures.
(String, List<Json>) walkRequest(String span, String instruction) {
  final found = _url.firstMatch(instruction);
  if (found == null) return (span, []);
  final start = found[0]!.replaceFirst(_trailing, '');
  var clicks = _aims(instruction);
  final out = <Json>[];
  final text = <String>[];
  for (final line in span.split('\n')) {
    final here = _url.firstMatch(line);
    final aims = _aims(line);
    text.add(line);
    if (here == null && aims.isEmpty) continue;
    final key = 'shot-${out.length + 1}';
    text.add('\n[[[IMG:$key]]]\n');
    final cap = {
      'key': key,
      'walk': 'guide',
      'fresh': here != null,
      'alt': key,
    };
    if (here != null) {
      out.add({
        ...cap,
        'url': here[0]!.replaceFirst(_trailing, ''),
        'steps': <Json>[],
        'highlight': {'text': '', 'role': '', 'within': '', 'nth': 0},
      });
      continue;
    }
    out.add({
      ...cap,
      'url': start,
      'steps': [
        for (final aim in clicks) {'kind': 'click', ...aim},
      ],
      'highlight': aims.last,
    });
    clicks = [aims.last];
  }
  return (text.join('\n'), out);
}

/// Deterministic stand-in for tests and the headless E2E.
///
/// Markers in the brief/instruction steer it: `[noq]` skips intake,
/// `[2rounds]` asks a second round, `[fail]` throws [ClaudeError], `[slow]`
/// stalls first, `[fakeimg]` links an image the draft does not hold, `[shot]`
/// asks for a screenshot of the first URL in the span (a first draft: the
/// brief), clicking each „quoted” text, like the real Claude reading a how-to;
/// `[walk] <kuhy's setup>` turns the span's steps into one walkthrough
/// ([walkRequest]).
class FakeClaude implements Claude {
  /// [sleep] is what `[slow]` waits with.
  new({this.sleep = Future<void>.delayed});

  /// Waits.
  final Future<void> Function(Duration) sleep;

  // `[slow]` stalls for $DRAFT_STUDIO_FAKE_SLOW s (a run to restart under);
  // `[fail]` fails.
  Future<void> _maybeFail(Context ctx) async {
    bool has(String marker) =>
        ctx.brief.contains(marker) || ctx.instruction.contains(marker);
    if (has('[slow]')) {
      final s = double.parse(getenv('DRAFT_STUDIO_FAKE_SLOW') ?? '5');
      await sleep(Duration(microseconds: (s * 1e6).round()));
    }
    if (has('[fail]')) throw const ClaudeError('fake failure');
  }

  /// Two questions, then an optional second round, then none.
  @override
  Future<Json> intake(Context ctx) async {
    await _maybeFail(ctx);
    final lang = ctx.lang.isNotEmpty
        ? ctx.lang
        : (_polish.hasMatch(ctx.brief) ? 'pl' : 'en');
    final q = lang == 'pl' ? 'Pytanie' : 'Question';
    final questions = switch (ctx.intake.length) {
      _ when ctx.brief.contains('[noq]') => <String>[],
      0 => ['$q 1: who reads it?', '$q 2: what tone?'],
      2 when ctx.brief.contains('[2rounds]') => ['$q 3: any deadline?'],
      _ => <String>[],
    };
    return {'lang': lang, 'questions': questions};
  }

  /// Brief plus the answers, one paragraph each.
  @override
  Future<Json> draft(Context ctx) async {
    await _maybeFail(ctx);
    final answers = ctx.intake.map((item) => item['a']).join('\n\n');
    var text = 'Draft for ${ctx.brief.trim()}.\n\n$answers\n\nBest regards'
        .trim();
    if (ctx.brief.contains('[fakeimg]')) {
      text += '\n\n![](assets/$fakeImage)';
    }
    final captures = ctx.brief.contains('[shot]')
        ? shotRequest(ctx.brief, '')
        : <Json>[];
    if (captures.isNotEmpty) text += '\n\n[[[IMG:$shotKey]]]';
    final lang = ctx.lang.isEmpty ? 'en' : ctx.lang;
    return {
      'text': text,
      'subject': ctx.kind == 'mail' ? '[$lang] Subject from Claude' : '',
      'captures': captures,
    };
  }

  /// Echoes the span and question, tagged with the language.
  @override
  Future<String> ask(Context ctx) async {
    await _maybeFail(ctx);
    final (start, end) = ctx.sel ?? (0, 0);
    final lang = ctx.lang.isEmpty ? 'en' : ctx.lang;
    return "[$lang] About '${ctx.text.substring(start, end)}': "
        '${ctx.instruction}';
  }

  /// `{"replacement", "captures"}` (`[shot]`: the span, then a marker line).
  @override
  Future<Json> rewrite(Context ctx) async {
    await _maybeFail(ctx);
    final (start, end) = ctx.sel ?? (0, ctx.text.length);
    final span = ctx.text.substring(start, end);
    if (ctx.instruction.startsWith('[walk]')) {
      final (text, captures) = walkRequest(span, ctx.instruction);
      return {'replacement': text, 'captures': captures};
    }
    if (ctx.instruction == '[shot]') {
      final captures = shotRequest(span, '${ctx.text}\n${ctx.brief}');
      final marker = captures.isEmpty ? '' : '\n\n[[[IMG:$shotKey]]]';
      return {'replacement': '$span$marker', 'captures': captures};
    }
    return {'replacement': _edit(ctx, span), 'captures': <Json>[]};
  }

  /// Swaps the failed text for the `seen` label it folds to; unchanged when
  /// none does.
  @override
  Future<Json> fixCapture(Context ctx, Json capture, Json error) async {
    await _maybeFail(ctx);
    final wrong = error['text'];
    final seen = {
      for (final label in error['seen'] as List? ?? const [])
        fold('$label'): label,
    };
    final fixed = seen[fold('$wrong')] ?? wrong;
    Json swap(Object? aim) {
      final old = aim! as Json;
      return {
        ...old,
        for (final k in ['text', 'within'])
          if (old[k] == wrong) k: fixed,
      };
    }

    return {
      ...capture,
      'steps': [for (final step in capture['steps']! as List) swap(step)],
      'highlight': swap(capture['highlight']),
    };
  }

  // Deterministic edits so diffs have both kept and changed words.
  String _edit(Context ctx, String span) {
    if (ctx.previous.isNotEmpty) {
      // A revision drops the old replacement's last word, so it differs from
      // both texts.
      final cut = ctx.previous.lastIndexOf(' ');
      return cut < 0
          ? '${ctx.previous} revised'
          : ctx.previous.substring(0, cut);
    }
    switch (ctx.instruction) {
      case 'shout':
        return span.toUpperCase();
      case 'lang':
        return '[${ctx.lang}] $span';
      case '[fakeimg]':
        return '$span rewritten\n\n![](assets/$fakeImage)';
    }
    final words = span.split(' ');
    if (words.length < 3) return '$span rewritten';
    words[1] = '2';
    return '${words.join(' ')} better';
  }
}

/// Picks the adapter from `DRAFT_STUDIO_CLAUDE` (cli by default, fake for
/// tests).
Claude makeClaude() => switch (environment['DRAFT_STUDIO_CLAUDE'] ?? 'cli') {
  'fake' => FakeClaude(),
  'cli' => CliClaude(binary: claudeBinary()),
  final mode => throw ValueError(
    "DRAFT_STUDIO_CLAUDE must be cli or fake, not '$mode'",
  ),
};
