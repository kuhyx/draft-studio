/// The HTTP server over a fake browser and a scripted Claude (Python's `app`
/// fixture with `use`, `text_draft`, `propose`, `held` and `grant`).
library;

import 'dart:convert';

import 'package:draft_studio_server/src/api.dart';
import 'package:draft_studio_server/src/capture/service.dart';
import 'package:draft_studio_server/src/claude.dart';
import 'package:draft_studio_server/src/jobs.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/loginwin.dart';
import 'package:draft_studio_server/src/server.dart';
import 'package:draft_studio_server/src/store.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'app.dart';
import 'held_rig.dart';

/// [ScriptClaude] whose fixes may look at the error, and that records the last
/// context.
class WebClaude extends ScriptClaude {
  /// Claude's correction of a capture that failed with an error.
  Json Function(Json capture, Json error)? onError;

  @override
  Future<Json> fixCapture(Context ctx, Json capture, Json error) async =>
      onError?.call(capture, error) ??
      await super.fixCapture(ctx, capture, error);
}

/// A served app and the fakes under it.
class Web {
  new _(this.app, this.claude, this.launcher);

  /// The server.
  final App app;

  /// Who writes.
  final WebClaude claude;

  /// Its browser.
  final FakeLauncher launcher;

  /// Starts a server; [make] gives each run's page.
  static Future<Web> start({
    Object Function()? make,
    Jobs? Function(String data)? jobs,
    SpawnWindow? spawn,
  }) async {
    final claude = WebClaude();
    final launcher = FakeLauncher(make);
    final app = await startApp(
      claude: claude,
      launcher: launcher,
      jobs: jobs,
      spawn: spawn,
    );
    return Web._(app, claude, launcher);
  }

  /// A new server over the same data folder, as after a restart: everything
  /// held in memory is gone, [launcher] included.
  Future<Web> restart() async {
    await app.close();
    final root = app.root;
    final store = Store(p.join(root, 'data'));
    final next = FakeLauncher(launcher.make);
    final server = await makeServer(
      Deps(
        store: store,
        claude: claude,
        gmail: app.gmail,
        dist: p.join(root, 'dist'),
        locales: p.join(root, 'locales'),
        build: 'abc123',
      ),
      0,
      captures: CaptureService(store, launcher: next),
      spawn: (origin, dataDir, unit) =>
          fail('a test tried to open a real login window'),
    );
    final served = App(server, store, app.gmail, root);
    addTearDown(served.close);
    return Web._(served, claude, next);
  }

  /// A plain draft holding [text].
  String textDraft(String text) {
    final did = '${app.store.create('text')['id']}';
    app.store.save(did, {'text': text, 'brief': 'Guide', 'phase': 'editing'});
    return did;
  }

  /// `POST /propose` on [needle] of the draft's text.
  Future<(int, Json)> propose(
    String did,
    String needle, [
    String instruction = '[shot]',
  ]) {
    final text = '${app.store.get(did)['text']}';
    final start = text.indexOf(needle);
    return call('POST', '/api/drafts/$did/propose', {
      'text': text,
      'from': start,
      'to': start + needle.length,
      'instruction': instruction,
    });
  }

  /// A request whose answer is an object.
  Future<(int, Json)> call(String method, String path, [Object? body]) async {
    final (status, out) = await app.call(method, path, body);
    return (status, out! as Json);
  }

  /// A draft whose proposal is held: its id and the view.
  Future<(String, Json)> hold([String text = save]) async {
    final did = textDraft(text);
    final (status, body) = await propose(did, text);
    expect(status, 202, reason: jsonEncode(body));
    return (did, body['held']! as Json);
  }

  /// `GET /api/drafts/<id>/held`.
  Future<Json> held(String did) async {
    final (status, body) = await call('GET', '/api/drafts/$did/held');
    expect(status, 200);
    return body;
  }

  /// The holds of [did] that still wait.
  Future<List<Json>> heldOf(String did) async =>
      ((await held(did))['held']! as List).cast<Json>();

  /// The released answers of [did].
  Future<List<Json>> releasedOf(String did) async =>
      ((await held(did))['released']! as List).cast<Json>();

  /// The one released answer of [did], with nothing left waiting.
  Future<Json> landed(String did) async {
    expect(await heldOf(did), isEmpty);
    return (await releasedOf(did)).single;
  }

  /// `POST /api/drafts/<id>/held {"retry": hid}`.
  Future<Json> retry(String did, Object? hid) async =>
      (await call('POST', '/api/drafts/$did/held', {'retry': hid})).$2;

  /// `POST /api/captures/<rid>/grant`.
  Future<(int, Json)> grant(Object? rid) =>
      call('POST', '/api/captures/$rid/grant', <String, Object?>{});

  /// The permission requests still open.
  Future<List<Object?>> pending() async =>
      (await call('GET', '/api/captures/pending')).$2['requests']!
          as List<Object?>;

  /// The proposals of [did].
  List<Json> proposals(String did) =>
      (app.store.get(did)['proposals']! as List).cast<Json>();

  /// History entries of [type].
  List<Json> logged(String did, String type) => [
    for (final e in app.store.history(did))
      if (e['type'] == type) e,
  ];

  /// The `failed` list of the one held answer the proposal became, with no
  /// proposal landed.
  List<Object?> failedHold(String did, (int, Json) reply) {
    final (status, body) = reply;
    expect(status, 202, reason: jsonEncode(body));
    final view = body['held']! as Json;
    expect(proposals(did), isEmpty);
    expect(view['requests'], isEmpty);
    expect(view['failed'], isNotEmpty);
    return view['failed']! as List<Object?>;
  }
}
