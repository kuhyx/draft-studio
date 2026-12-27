/// The JSON route bodies, apart from the HTTP side in `server.dart`.
library;

import 'dart:typed_data';

import 'package:draft_studio_server/src/apiutil.dart';
import 'package:draft_studio_server/src/approval.dart' as approval;
import 'package:draft_studio_server/src/capture/service.dart';
import 'package:draft_studio_server/src/claude.dart';
import 'package:draft_studio_server/src/errors.dart';
import 'package:draft_studio_server/src/export.dart' as export_;
import 'package:draft_studio_server/src/held.dart';
import 'package:draft_studio_server/src/heldapi.dart';
import 'package:draft_studio_server/src/heldjobs.dart' show HeldHost;
import 'package:draft_studio_server/src/intakeapi.dart' as intakeapi;
import 'package:draft_studio_server/src/jobs.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/mail.dart';
import 'package:draft_studio_server/src/mailhtml.dart' as mailhtml;
import 'package:draft_studio_server/src/proposals.dart' as proposals;
import 'package:draft_studio_server/src/shotout.dart';
import 'package:draft_studio_server/src/shots.dart';
import 'package:draft_studio_server/src/store.dart';
import 'package:path/path.dart' as p;

/// Everything a request needs.
final class Deps {
  /// The parts of one server.
  const new({
    required this.store,
    required this.claude,
    required this.gmail,
    required this.dist,
    required this.locales,
    required this.build,
    this.jobs,
  });

  /// The drafts.
  final Store store;

  /// Writes and answers.
  final Claude claude;

  /// Saves Gmail drafts.
  final Gmail gmail;

  /// The folder of the built web page.
  final String dist;

  /// The folder of the locale files.
  final String locales;

  /// Names the build the page came from.
  final String build;

  /// Restart-safe jobs; null runs every call as it is.
  final Jobs? jobs;
}

/// The route bodies.
class Api implements HeldHost {
  /// Routes over [d] and the one capture service of the server.
  new(this.d, this.captures);

  /// What the server is made of.
  final Deps d;

  /// Takes screenshots.
  @override
  final CaptureService captures;

  @override
  Jobs? get jobs => d.jobs;

  /// The context of one call, with the draft's stored image names (the only
  /// ones it may link).
  Context ctx(
    String draftId,
    Json state, {
    String? text,
    (int, int)? sel,
    String instruction = '',
    String previous = '',
  }) => context(
    state,
    text: text,
    sel: sel,
    instruction: instruction,
    previous: previous,
    assets: stored(d.store, draftId),
  );

  /// The context an answer was made in (`shots.dart` asks Claude to fix a
  /// capture in it).
  Context contextFor(Json rec) {
    final draftId = rec['draftId']! as String;
    final state = d.store.get(draftId);
    if (rec['kind'] == 'draft') return ctx(draftId, state);
    final ask = rec['ask']! as Json;
    return ctx(
      draftId,
      state,
      text: ask['text']! as String,
      sel: (ask['from']! as int, ask['to']! as int),
      instruction: ask['instruction']! as String,
      previous: ask['previous']! as String,
    );
  }

  /// The capture pipeline of this server.
  @override
  Shots shots() => Shots(d.store, d.claude, captures, contextFor);

  /// GET /api/drafts/`id`/held.
  Future<Json> listing(String draftId) => HeldApi(shots()).listing(draftId);

  /// POST /api/drafts/`id`/held.
  @override
  Future<Json> held(String draftId, Json body) async {
    try {
      final job = d.jobs?.tag()['job'] ?? '';
      return await HeldApi(shots()).post(draftId, body, job: job);
    } on BadHeld {
      throw ApiError(400, 'bad-held');
    } on HeldNotFound {
      throw ApiError(404, 'not-found');
    }
  }

  /// Stores the brief and starts the intake (`intakeapi.dart`).
  Future<Json> brief(String draftId, Json body) =>
      intakeapi.brief(this, draftId, body);

  /// Stores the answers and goes on (`intakeapi.dart`).
  Future<Json> intake(String draftId, Json body) =>
      intakeapi.intake(this, draftId, body);

  /// A question about the marked span; Claude answers without editing.
  Future<Json> ask(String draftId, Json body) async {
    final (text, start, end) = span(body);
    final question = body['question'];
    if (question is! String || question.trim().isEmpty) {
      throw ApiError(400, 'bad-question');
    }
    final found = d.store.get(draftId);
    // A position inside a surrogate pair must not split it.
    final sel = (proposals.units(text, start), proposals.units(text, end));
    final answer = await d.claude.ask(
      ctx(draftId, found, text: text, sel: sel, instruction: question),
    );
    // The store answers a replayed job with what it already wrote.
    return d.store.addAsk(draftId, {
      'from': start,
      'to': end,
      'span': proposals.cut(text, start, end),
      'question': question,
      'answer': answer,
      ...?d.jobs?.tag(),
    });
  }

  /// A replacement for the marked span, which the writer accepts or rejects.
  Future<Json> propose(String draftId, Json body) =>
      landRewrite(draftId, body, null, tag: d.jobs?.tag() ?? const {});

  /// Lands a replacement for the marked span of [body]: [written]
  /// (`replacement` and `captures`), or Claude's when that is null. [tag] names
  /// the job, and who wrote it when that was the phone.
  Future<Json> landRewrite(
    String draftId,
    Json body,
    Json? written, {
    required Json tag,
  }) async {
    final (text, start, end) = span(body);
    // previous: the pending replacement kuhy commented on; Claude revises it.
    // revises: the pending proposals this answer replaces (landing checks
    // they still are).
    final instruction = body.containsKey('instruction')
        ? body['instruction']
        : '';
    if (instruction is! String) throw ApiError(400, 'bad-instruction');
    final previous = body.containsKey('previous') ? body['previous'] : '';
    if (previous is! String) throw ApiError(400, 'bad-previous');
    final revises = body.containsKey('revises') ? body['revises'] : <Object?>[];
    if (revises is! List || !revises.every((i) => i is int)) {
      throw ApiError(400, 'bad-revises');
    }
    final found = d.store.get(draftId);
    final out =
        written ??
        await d.claude.rewrite(
          ctx(
            draftId,
            found,
            text: text,
            sel: (proposals.units(text, start), proposals.units(text, end)),
            instruction: instruction,
            previous: previous,
          ),
        );
    final meta = found['meta']! as Json;
    // kuhy's instruction is his own words too: a walkthrough's start URL is
    // often only there.
    final sources = [
      meta['brief'],
      text,
      previous,
      instruction,
      for (final item in meta['intake']! as List<Object?>)
        (item! as Json)['a'] ?? '',
    ].join('\n');
    // kuhy's own links (his span, the replacement he commented on) stay;
    // Claude may only add stored ones.
    final rec = <String, Object?>{
      'draftId': draftId,
      'kind': 'proposal',
      'ask': <String, Object?>{
        'text': text,
        'from': start,
        'to': end,
        'instruction': instruction,
        'previous': previous,
        'revises': revises,
      },
      'kuhy': '${proposals.cut(text, start, end)}\n$previous',
      'sources': sources,
      'answer': <String, Object?>{'text': out['replacement'], 'subject': ''},
      // A replay finds this answer held (`shots.dart`).
      ...tag,
    };
    return await shots().answer(rec, out['captures']! as List<Object?>);
  }

  /// Saves the approved mail as a Gmail draft.
  Future<Json> gmail(String draftId) async {
    final store = d.store;
    if ((store.get(draftId)['meta']! as Json)['kind'] != 'mail') {
      throw ApiError(400, 'not-mail');
    }
    final (meta, text) = _approved(draftId);
    final folder = p.join(store.root, 'drafts', draftId, 'assets');
    final Mail mail;
    try {
      mail = mailhtml.build(
        meta['to']! as String,
        meta['subject']! as String,
        text,
        (name) {
          // Validates the name and sniffs the type.
          final (data, mime) = store.asset(draftId, name);
          return (p.join(folder, name), data, mime);
        },
      );
    } on MailError catch (e) {
      throw ApiError(e.code == 'too-large' ? 413 : 400, e.code);
    }
    final out = await d.gmail.upsert(
      mail,
      meta['gmailDraftId']! as String,
      draftId,
    );
    store
      ..updateMeta(draftId, {'gmailDraftId': out['id']})
      ..log(draftId, {'type': 'gmail', ...out});
    return out;
  }

  (Json, String) _approved(String draftId) {
    try {
      return approval.approvedMail(d.store, draftId);
    } on approval.ApprovalError catch (e) {
      throw ApiError(409, e.code);
    }
  }

  /// The approved draft as a PDF and its Content-Disposition.
  Future<(Uint8List, String)> exportPdf(String draftId) async {
    final (meta, text) = _approved(draftId);
    final title = export_.titleOf(meta, text);
    final page = export_.document(
      title,
      meta['lang']! as String,
      text,
      (name) => d.store.asset(draftId, name),
    );
    try {
      final pdf = await export_.render(page, export_.workDir(d.store.root));
      return (pdf, export_.disposition(title));
    } on export_.ExportError catch (e) {
      throw ApiError(e.status, e.code);
    }
  }

  /// The approve and unapprove actions.
  Json approval_(String draftId, String action, Json body) {
    if (action == 'unapprove') return approval.unapprove(d.store, draftId);
    final text = body['text'];
    if (text is! String) throw ApiError(400, 'bad-text');
    try {
      return approval.approve(d.store, draftId, text);
    } on approval.ApprovalError catch (e) {
      throw ApiError(409, e.code);
    }
  }

  /// Brings back an old version.
  Json restore(String draftId, Json body) {
    // Python's int(): numbers, booleans and digit strings; anything else is a
    // fault of the request that gets no answer.
    final version = switch (body.containsKey('v') ? body['v'] : -1) {
      final int v => v,
      final double v => v.toInt(),
      final bool v => v ? 1 : 0,
      final String v => int.parse(v.trim()),
      _ => throw const FormatException('bad version'),
    };
    try {
      return d.store.restore(draftId, version);
    } on KeyError {
      // As Python, a missing draft ends here too.
      throw ApiError(404, 'no-version');
    }
  }

  /// Autosave.
  Json save(String draftId, Object? body) {
    if (body is! Json) throw ApiError(400, 'bad-json');
    final base = body.remove('base');
    if (base != null && (base is! int || base < 0)) {
      throw ApiError(400, 'bad-save');
    }
    try {
      return d.store.save(draftId, body, base: base as int?);
    } on StaleBase catch (e) {
      // Another tab saved first: it rebases on this state.
      throw ApiError(409, 'stale', extra: {'state': e.state});
    } on ValueError {
      throw ApiError(400, 'bad-save');
    }
  }
}
