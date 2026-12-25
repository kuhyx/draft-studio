/// The brief and intake rounds: ask Claude the next questions, or write the
/// first draft.
///
/// Both are jobs (jobs.dart). What they land is tagged with the job id in the
/// same write (`Store.save(job: ...)`, the held record), so a replay after a
/// restart lands once.
library;

import 'package:draft_studio_server/src/api.dart';
import 'package:draft_studio_server/src/apiutil.dart';
import 'package:draft_studio_server/src/claude.dart';
import 'package:draft_studio_server/src/json.dart';

List<Json> _rounds(Json meta) => (meta['intake']! as List).cast<Json>();

/// Asks the next intake round, or writes the first draft when Claude is ready.
Future<Json> nextStep(Api api, String draftId) async {
  final store = api.d.store;
  final claude = api.d.claude;
  var state = store.get(draftId);
  final tag = api.d.jobs?.tag() ?? const <String, String>{};
  var meta = state['meta']! as Json;
  final rounds = {for (final item in _rounds(meta)) item['round']}.length;
  var result = <String, Object?>{
    'lang': meta['lang'],
    'questions': <Object?>[],
  };
  if (rounds < maxIntakeRounds) {
    result = await claude.intake(api.ctx(draftId, state));
  }
  // Read again: the draft may have changed while Claude thought.
  state = store.get(draftId);
  if ((state['meta']! as Json)['lang'] == '') {
    state = store.save(draftId, {'lang': result['lang']}, kind: 'lang');
  }
  meta = state['meta']! as Json;
  final questions = result['questions']! as List;
  if (questions.isNotEmpty) {
    final pending = [
      for (final q in questions) {'q': q, 'a': null, 'round': rounds},
    ];
    final patch = {
      'intake': [..._rounds(meta), ...pending],
      'phase': 'intake',
    };
    state = store.save(draftId, patch, kind: 'intake', job: tag['job'] ?? '');
    return {'questions': questions, 'state': state, 'stripped': <Object?>[]};
  }
  final draft = await claude.draft(api.ctx(draftId, state));
  state = store.get(draftId);
  meta = state['meta']! as Json;
  final kuhy = [
    meta['brief']! as String,
    state['text']! as String,
    for (final item in _rounds(meta)) item['a'] as String? ?? '',
  ].join('\n');
  return await api.shots().answer({
    'draftId': draftId,
    'kind': 'draft',
    'ask': <String, Object?>{},
    'kuhy': kuhy,
    'sources': kuhy,
    ...tag,
    'answer': {'text': draft['text'], 'subject': draft['subject']},
  }, draft['captures']! as List<Object?>);
}

/// Stores the brief and starts the intake.
Future<Json> brief(Api api, String draftId, Json body) {
  final text = body['brief'];
  if (text is! String || text.trim().isEmpty) {
    throw ApiError(400, 'bad-brief');
  }
  api.d.store.save(draftId, {
    'brief': text,
    'intake': <Object?>[],
  }, kind: 'brief');
  return nextStep(api, draftId);
}

/// Fills the open questions with answers, then takes the next step.
Future<Json> intake(Api api, String draftId, Json body) {
  final answers = body['answers'];
  if (answers is! List || !answers.every((a) => a is String)) {
    throw ApiError(400, 'bad-answers');
  }
  final state = api.d.store.get(draftId);
  final items = [
    for (final item in _rounds(state['meta']! as Json)) {...item},
  ];
  final open = items.where((item) => item['a'] == null).toList();
  for (final (i, item) in open.indexed) {
    item['a'] = i < answers.length ? answers[i] : '';
  }
  api.d.store.save(draftId, {'intake': items}, kind: 'intake');
  return nextStep(api, draftId);
}
