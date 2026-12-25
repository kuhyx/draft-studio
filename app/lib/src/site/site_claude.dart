/// Intake, questions and rewrites in the demo, where the visitor's own chatbot
/// stands in for Claude. What an answer may hold follows the server's rules.
library;

// The server package has no public library; the demo shares its pure modules.
// ignore_for_file: implementation_imports

import 'package:draft_studio_app/src/site/site_drafts.dart';
import 'package:draft_studio_app/src/site/site_prompt.dart';
import 'package:draft_studio_server/src/claude.dart'
    show Context, maxIntakeRounds;
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/keepimg.dart' as keepimg;
import 'package:draft_studio_server/src/links.dart';
import 'package:draft_studio_server/src/proposals.dart' as proposals;
import 'package:draft_studio_server/src/shotreq.dart' as shotreq;

/// Has the visitor carry [prompt] to a chatbot; answers the fields of the
/// reply to [call], or null when he gives up.
typedef Chatbot = Future<Json?> Function(SiteCall call, String prompt);

/// The model calls of the demo.
class SiteClaude {
  /// Writes into [drafts] what [chatbot] brings back.
  const new(this.drafts, this.chatbot);

  /// The visitor's drafts.
  final SiteDrafts drafts;

  /// Where the answers come from.
  final Chatbot chatbot;

  /// Takes the brief and goes on to the next step.
  Future<Json> brief(String id, Json body) async {
    final brief = body['brief'];
    if (brief is! String || brief.trim().isEmpty) {
      throw const SiteError('bad-brief');
    }
    await drafts.save(id, {'brief': brief, 'intake': <Object?>[]});
    return await _nextStep(id);
  }

  /// Stores the answers to the open questions and goes on.
  Future<Json> intake(String id, Json body) async {
    final answers = body['answers'];
    if (answers is! List || !answers.every((a) => a is String)) {
      throw const SiteError('bad-answers');
    }
    await drafts.change(id, (r) {
      var next = 0;
      drafts.apply(r, {
        'intake': [
          for (final item in _intake(r))
            if (item['a'] != null)
              item
            else
              {...item, 'a': next < answers.length ? answers[next++] : ''},
        ],
      }, 'intake');
    });
    return await _nextStep(id);
  }

  /// Answers a question about the marked span; the draft stays.
  Future<Json> ask(String id, Json body) async {
    final (text, from, to) = _span(body);
    final question = body['question'];
    if (question is! String || question.trim().isEmpty) {
      throw const SiteError('bad-question');
    }
    final reply = await _call(
      SiteCall.ask,
      await _context(
        await drafts.read(id),
        text: text,
        sel: (from, to),
        instruction: question,
      ),
    );
    final entry = <String, Object?>{
      'from': from,
      'to': to,
      'span': text.substring(from, to),
      'question': question,
      'answer': reply['answer'],
      'ts': drafts.now(),
    };
    await drafts.change(id, (r) {
      ((r['meta']! as Json)['asks']! as List<Object?>).add(entry);
      (r['history']! as List<Object?>).add({'type': 'ask', ...entry});
    });
    return entry;
  }

  /// Asks for other words for the marked span.
  Future<Json> propose(String id, Json body) async {
    final (text, from, to) = _span(body);
    final instruction = body['instruction'] ?? '';
    if (instruction is! String) throw const SiteError('bad-instruction');
    final previous = body['previous'] ?? '';
    if (previous is! String) throw const SiteError('bad-previous');
    final revises = body['revises'] ?? <Object?>[];
    if (revises is! List || !revises.every((i) => i is int)) {
      throw const SiteError('bad-revises');
    }
    final context = await _context(
      await drafts.read(id),
      text: text,
      sel: (from, to),
      instruction: instruction,
      previous: previous,
    );
    final reply = await _call(SiteCall.rewrite, context);
    final span = text.substring(from, to);
    final own = '$span\n$previous';
    var (replacement, stripped) = _clean(
      reply['replacement']! as String,
      context.assets,
      own,
    );
    final (kept, extra) = keepimg.restore(
      replacement,
      [span, previous],
      instruction,
      const {},
    );
    if (extra.isNotEmpty) replacement = shotreq.substitute(kept, extra).$1;
    final (last, more) = _strip(replacement, context.assets, own);
    final landed = await drafts.change(id, (r) {
      final now = r['text']! as String;
      final moved = proposals.shift(proposals.changes(text, now), from, to);
      if (moved == null) return (outcome: 'stale', id: null);
      final added = proposals.add(
        r['prop']! as Json,
        moved.$1,
        moved.$2,
        last,
        revises: revises.cast<int>(),
        span: proposals.cut(now, moved.$1, moved.$2),
      );
      r['prop'] = added.data;
      return (outcome: added.outcome, id: added.id);
    });
    return {
      'replacement': last,
      'from': from,
      'to': to,
      'outcome': landed.outcome,
      'proposal': landed.id,
      'stripped': [...stripped, ...more],
      'dropped': <Object?>[],
      'partial': false,
    };
  }

  Future<Json> _nextStep(String id) async {
    var record = await drafts.read(id);
    final rounds = {for (final item in _intake(record)) item['round']}.length;
    if (rounds < maxIntakeRounds) {
      final reply = await _call(SiteCall.intake, await _context(record));
      final questions = reply['questions']! as List<Object?>;
      final state = await drafts.change(id, (r) {
        if ((r['meta']! as Json)['lang'] == '') {
          drafts.apply(r, {'lang': reply['lang']}, 'lang');
        }
        if (questions.isEmpty) return stateOf(r);
        return drafts.apply(r, {
          'intake': [
            ..._intake(r),
            for (final q in questions) {'q': q, 'a': null, 'round': rounds},
          ],
          'phase': 'intake',
        }, 'intake');
      });
      if (questions.isNotEmpty) return _step(state, questions: questions);
      record = await drafts.read(id);
    }
    final context = await _context(record);
    final reply = await _call(SiteCall.draft, context);
    final meta = record['meta']! as Json;
    final own = [
      meta['brief'],
      record['text'],
      for (final item in _intake(record)) item['a'] ?? '',
    ].join('\n');
    final (text, stripped) = _clean(
      reply['text']! as String,
      context.assets,
      own,
    );
    final subject = reply['subject']! as String;
    final state = await drafts.change(id, (r) {
      final meta = r['meta']! as Json;
      return drafts.apply(r, {
        'text': text,
        'phase': 'editing',
        'claude': [
          if (text.isNotEmpty) [0, text.length],
        ],
        if (meta['kind'] == 'mail' &&
            meta['subjectAuthor'] != 'you' &&
            subject.isNotEmpty)
          'subject': subject,
      }, 'draft');
    });
    return _step(state, stripped: stripped);
  }

  Json _step(
    Json state, {
    List<Object?> questions = const [],
    List<String> stripped = const [],
  }) => {
    'questions': questions,
    'state': state,
    'stripped': stripped,
    'dropped': <Object?>[],
  };

  Future<Context> _context(
    Json record, {
    String? text,
    (int, int)? sel,
    String instruction = '',
    String previous = '',
  }) async {
    final meta = record['meta']! as Json;
    return Context(
      kind: meta['kind']! as String,
      lang: meta['lang']! as String,
      brief: meta['brief']! as String,
      intake: [
        for (final item in _intake(record))
          if (item['a'] != null) item,
      ],
      text: text ?? record['text']! as String,
      subject: meta['subject']! as String,
      sel: sel,
      instruction: instruction,
      previous: previous,
      assets: await drafts.assets(meta['id']! as String),
    );
  }

  Future<Json> _call(SiteCall call, Context context) async =>
      await chatbot(call, fullPrompt(call, context)) ??
      (throw const SiteError('cancelled'));

  /// The answer without made-up pictures, and without screenshot markers:
  /// nothing here can take one.
  (String, List<String>) _clean(
    String answer,
    List<String> stored,
    String kuhy,
  ) {
    final (text, stripped) = _strip(answer, stored, kuhy);
    return (shotreq.substitute(text, const {}).$1, stripped);
  }

  (String, List<String>) _strip(
    String answer,
    List<String> stored,
    String kuhy,
  ) {
    try {
      return stripInvented(answer, stored, kuhy: kuhy);
    } on LinkError {
      throw const SiteError('claude', status: 502);
    }
  }
}

List<Json> _intake(Json record) =>
    ((record['meta']! as Json)['intake']! as List<Object?>).cast<Json>();

(String, int, int) _span(Json body) {
  if ((body['text'], body['from'], body['to'])
      case (final String text, final int from, final int to)
      when 0 <= from && from <= to && to <= text.length) {
    // A position inside a surrogate pair must not split it.
    return (text, proposals.units(text, from), proposals.units(text, to));
  }
  throw const SiteError('bad-span');
}
