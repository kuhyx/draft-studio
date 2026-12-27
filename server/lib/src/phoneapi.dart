/// `POST /api/drafts/<id>/phone`: hands over what the phone wrote while this PC
/// was out of reach (the `flutter/` package).
///
/// Every body has `job` (the phone's own id for the answer, a ULID), `by`
/// (`phoneClaude` or `phoneModel`) and `kind`:
///
/// - `ask`: `text`, `from`, `to`, `question`, `answer`;
/// - `proposal`: `text`, `from`, `to`, `instruction`, `previous`, `revises`,
///   `replacement`;
/// - `start`: `brief`, `intake` (`[{"q", "a", "round"}]`), `lang`, `subject`,
///   `text` (empty while questions are open).
///
/// Answer: `{"outcome", "proposal", "state"}`. The outcome is `ok`, `known`
/// (this job landed before, nothing was written), or one of the landing's own
/// (`proposalapi.land`): `stale`, `gone`, `overlap`. `gone` also means a start
/// whose place is taken, and a text whose links could not be cleaned; the
/// history keeps both. 400 `bad-phone`: not such a body.
///
/// An answer lands once, by its `job`, and never on text it was not written
/// for: only a draft without any text takes the phone's as its own, everywhere
/// else it is a proposal.
library;

import 'package:draft_studio_server/src/api.dart';
import 'package:draft_studio_server/src/apiutil.dart';
import 'package:draft_studio_server/src/claude.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/proposals.dart' as proposals;
import 'package:draft_studio_server/src/shotreq.dart';
import 'package:draft_studio_server/src/store.dart';

final _job = RegExp(r'^[0-9A-HJKMNP-TV-Z]{26}$');

Never _bad() => throw ApiError(400, 'bad-phone');

String _string(Json body, String key) => switch (body[key]) {
  final String value => value,
  _ => _bad(),
};

/// The phone has no browser: a screenshot it asks for all the same is cut.
String _unshot(String text) => substitute(text, const {}).$1;

/// Lands one answer of the phone.
Future<Json> land(Api api, String draftId, Json body) async {
  final store = api.d.store;
  final (job, by, kind) = (body['job'], body['by'], body['kind']);
  if (job is! String || !_job.hasMatch(job)) _bad();
  if (by is! String || !proposals.phoneWriters.contains(by)) _bad();
  final run = switch (kind) {
    'ask' => _ask,
    'proposal' => _proposal,
    'start' => _start,
    _ => _bad(),
  };
  final asks = (store.meta(draftId)['asks']! as List).cast<Json>();
  final known =
      store.landed(draftId, job) || asks.any((ask) => ask['job'] == job);
  Json out;
  try {
    out = known
        ? const {'outcome': 'known'}
        : await run(api, draftId, body, {'job': job, 'by': by});
  } on ClaudeError catch (e) {
    // `shotout.strip`: it links images the draft does not hold.
    _note(store, draftId, {'job': job, 'by': by}, {...body, 'why': '$e'});
    out = const {'outcome': 'gone'};
  }
  return {
    'outcome': out['outcome'] ?? 'ok',
    'proposal': out['proposal'],
    'state': store.get(draftId),
  };
}

/// Keeps [entry] in the history, once for each job.
void _note(Store store, String draftId, Json tag, Json entry) {
  final noted = store
      .history(draftId)
      .any((h) => h['type'] == 'phone' && h['job'] == tag['job']);
  if (!noted) store.log(draftId, {...entry, 'type': 'phone', ...tag});
}

Future<Json> _ask(Api api, String draftId, Json body, Json tag) async {
  final (text, start, end) = span(body);
  final (question, answer) = (_string(body, 'question'), body['answer']);
  if (question.trim().isEmpty || answer is! String) _bad();
  api.d.store.addAsk(draftId, {
    'from': start,
    'to': end,
    'span': proposals.cut(text, start, end),
    'question': question,
    'answer': answer,
    ...tag,
  });
  return const {};
}

Future<Json> _proposal(Api api, String draftId, Json body, Json tag) =>
    api.landRewrite(draftId, body, {
      'replacement': _unshot(_string(body, 'replacement')),
      'captures': const <Object?>[],
    }, tag: tag);

/// A first draft, or the questions before it.
Future<Json> _start(Api api, String draftId, Json body, Json tag) async {
  final store = api.d.store;
  final brief = _string(body, 'brief');
  if (brief.trim().isEmpty) _bad();
  final intake = [
    for (final item
        in body['intake'] is List ? body['intake']! as List : _bad())
      if (item case {
        'q': final String q,
        'a': final String? a,
        'round': final int round,
      })
        {'q': q, 'a': a, 'round': round}
      else
        _bad(),
  ];
  final lang = _string(body, 'lang');
  final subject = _string(body, 'subject');
  final text = _unshot(_string(body, 'text'));
  final state = store.get(draftId);
  final (now, meta) = (state['text']! as String, state['meta']! as Json);
  final empty =
      now.isEmpty && const ['brief', 'intake'].contains(meta['phase']);
  final said = {'brief': brief, 'intake': intake};
  final before = {'brief': meta['brief'], 'intake': meta['intake']};
  _note(store, draftId, tag, {
    'kind': 'start',
    ...said,
    'text': text,
    'subject': subject,
    // What this start replaces on the PC stays readable.
    if (empty && meta['brief'] != '' && !sameJson(said, before))
      'before': before,
  });
  if (empty) {
    store.save(
      draftId,
      {
        ...said,
        if (meta['lang'] == '') 'lang': lang,
        if (text.isEmpty) 'phase': 'intake',
      },
      kind: 'intake',
      job: text.isEmpty ? '${tag['job']}' : null,
    );
  }
  if (text.isEmpty) return {'outcome': empty ? 'ok' : 'gone'};
  // kuhy's own links stay, his answers on the phone included.
  final kuhy = [
    now,
    meta['brief'],
    brief,
    for (final item in [...meta['intake']! as List, ...intake])
      (item as Map)['a'] ?? '',
  ].join('\n');
  return await api.shots().answer({
    'draftId': draftId,
    'kind': empty ? 'draft' : 'proposal',
    'ask': empty
        ? <String, Object?>{}
        : <String, Object?>{
            'text': now,
            'from': 0,
            'to': now.length,
            'instruction': '',
            'previous': '',
            'revises': <Object?>[],
          },
    'kuhy': kuhy,
    'sources': kuhy,
    ...tag,
    'answer': <String, Object?>{'text': text, 'subject': subject},
  }, const []);
}
