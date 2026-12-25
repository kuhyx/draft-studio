/// The real `Api` over a fake browser that can be cut mid-run, and its
/// restart on the same data (Python's `tests/held_rig.py`, without HTTP).
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:draft_studio_server/src/api.dart';
import 'package:draft_studio_server/src/capture/browser.dart';
import 'package:draft_studio_server/src/capture/page.dart';
import 'package:draft_studio_server/src/capture/service.dart';
import 'package:draft_studio_server/src/capture/volatile.dart';
import 'package:draft_studio_server/src/claude.dart';
import 'package:draft_studio_server/src/claude_fake.dart';
import 'package:draft_studio_server/src/gmail.dart';
import 'package:draft_studio_server/src/heldjobs.dart' as heldjobs;
import 'package:draft_studio_server/src/jobapi.dart' as jobapi;
import 'package:draft_studio_server/src/jobs.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/store.dart';
import 'package:path/path.dart' as p;

import 'capture_fakes.dart';
import 'imgdata.dart';
import 'temp.dart';

/// The panel kuhy's text names.
const url = 'https://panel.example/';

/// A step that needs a permission.
const save = 'Otworzyć $url i kliknąć „Zapisz”.';

/// A step the deny-list stops.
const pay = 'Otworzyć $url i kliknąć „Zapłać”.';

/// What the save click would send.
const Request savePost = ('POST', '${url}api/save');

/// What the clicks of the fake panel would send.
const Map<String, List<Request>> effects = {
  'Zapisz': [savePost],
  'Zapłać': [('POST', '${url}api/pay')],
};

/// A fake tab whose screenshot is a real PNG.
class ShotPage extends FakePage {
  /// A page showing [texts].
  new(super.texts, {super.effects, super.scopes});

  @override
  Future<Uint8List> screenshot() async => png();
}

Page _panel() => ShotPage(['Zapisz'], effects: effects);

/// A fake browser; [make] returns the page of a run, or what it fails with.
///
/// Run number [cutAt] never ends, like a run of a killed server.
class FakeLauncher implements Launcher {
  /// Pages from [make].
  new([Object Function()? make, this.cutAt = 0]) : make = make ?? _panel;

  /// The next run's page or failure.
  Object Function() make;

  /// How many runs started.
  int runs = 0;

  /// The run that hangs for ever.
  int cutAt;

  /// Someone else holds the profile.
  bool held = false;

  /// Completes when the cut run started.
  final Completer<void> cut = Completer<void>();

  @override
  bool busy() => held;

  @override
  Future<T> open<T>(Future<T> Function(Page page) body) async {
    runs++;
    if (runs == cutAt) {
      cut.complete();
      return await Completer<T>().future;
    }
    final made = make();
    if (made is Exception) throw made;
    return await body(made as Page);
  }
}

/// Claude whose answers a test scripts; unset ones are the fake's.
class ScriptClaude extends FakeClaude {
  /// The answer of a proposal.
  Json Function()? onRewrite;

  /// The answer of a first draft.
  Json Function()? onDraft;

  /// Claude's correction of a capture.
  Json Function(Json capture)? onFix;

  @override
  Future<Json> rewrite(Context ctx) async =>
      onRewrite?.call() ?? await super.rewrite(ctx);

  @override
  Future<Json> draft(Context ctx) async =>
      onDraft?.call() ?? await super.draft(ctx);

  @override
  Future<Json> fixCapture(Context ctx, Json capture, Json error) async =>
      onFix?.call(capture) ?? await super.fixCapture(ctx, capture, error);
}

/// The capture service whose replies a test may script.
class ScriptService extends CaptureService {
  /// Captures into [store] with [launcher].
  new(super.store, {super.launcher});

  /// Answers [capture] instead of running it.
  Reply Function()? onCapture;

  @override
  Future<Reply> capture(
    String draftId,
    Object? body, {
    Duration wait = Duration.zero,
    String? follows,
  }) async =>
      onCapture?.call() ??
      await super.capture(draftId, body, wait: wait, follows: follows);
}

/// One data dir, booted again and again like the live service after a deploy.
class Rig {
  /// A data dir of its own; [jobs] keeps job files. Call it in `setUp` or a
  /// test.
  new({FakeLauncher? launcher, this.jobs = false}) {
    ownEnvironment();
    data = p.join(tempDir(), 'data');
    boot(launcher ?? FakeLauncher());
  }

  /// Whether the servers keep job files.
  final bool jobs;

  /// Who writes.
  final ScriptClaude claude = ScriptClaude();

  /// The data folder.
  late final String data;

  /// The running server.
  late Api api;

  /// Its browser.
  late FakeLauncher launcher;

  /// Its capture service.
  late ScriptService service;

  /// Its drafts.
  Store get store => api.d.store;

  /// Starts a server on the data.
  Api boot(FakeLauncher next) {
    final store = Store(data);
    final deps = Deps(
      store: store,
      claude: claude,
      gmail: FakeGmail(p.join(data, 'gmail-fake.json')),
      dist: data,
      locales: data,
      build: 'b1',
      jobs: jobs ? Jobs(data) : null,
    );
    launcher = next;
    service = ScriptService(store, launcher: next);
    return api = Api(deps, service);
  }

  /// The next server on the same data; it replays what was left.
  Future<Api> restart([FakeLauncher? next]) async {
    final fresh = boot(next ?? FakeLauncher());
    final found = fresh.jobs?.resume((j) => jobapi.replay(fresh, j)) ?? [];
    await Future.wait(found);
    return fresh;
  }

  /// The job files of one [op].
  List<Json> jobsOf(String op) => jobsUnder(data, op);

  /// A plain draft holding [text].
  String textDraft(String text, {String brief = 'Guide'}) {
    final did = '${store.create('text')['id']}';
    store.save(did, {'text': text, 'brief': brief, 'phase': 'editing'});
    return did;
  }

  /// A proposal on [needle] (the whole text by default).
  Future<Json> propose(
    String did, [
    String? needle,
    String instruction = '[shot]',
  ]) {
    final text = '${store.get(did)['text']}';
    final part = needle ?? text;
    final start = text.indexOf(part);
    return api.propose(did, {
      'text': text,
      'from': start,
      'to': start + part.length,
      'instruction': instruction,
    });
  }

  /// A draft whose proposal is held: its id and the view.
  Future<(String, Json)> hold([String text = save]) async {
    final did = textDraft(text);
    final body = await propose(did);
    return (did, body['held']! as Json);
  }

  /// `GET /api/drafts/<id>/held`.
  Future<Json> listing(String did) => api.listing(did);

  /// The `held` list of [did].
  Future<List<Json>> heldOf(String did) async =>
      ((await listing(did))['held']! as List).cast<Json>();

  /// The `released` list of [did].
  Future<List<Json>> releasedOf(String did) async =>
      ((await listing(did))['released']! as List).cast<Json>();

  Future<(int, Json)> _decision(String op, String rid, Json body) async {
    final (status, out) = await heldjobs.capture(
      api,
      'POST',
      '/api/captures/$rid/$op',
      () => body,
    );
    return (status, out as Json);
  }

  /// `POST /api/captures/<rid>/grant`.
  Future<(int, Json)> grant(String rid, [Json? body]) =>
      _decision('grant', rid, body ?? <String, Object?>{});

  /// `POST /api/captures/<rid>/deny`.
  Future<(int, Json)> deny(String rid) =>
      _decision('deny', rid, <String, Object?>{});
}

/// The job files of one [op] under the data folder [data].
List<Json> jobsUnder(String data, String op) {
  final dir = Directory(p.join(data, 'jobs'));
  if (!dir.existsSync()) return [];
  final paths = [for (final e in dir.listSync()) p.join(e.path, 'job.json')]
    ..sort();
  return [
    for (final path in paths)
      if (File(path).existsSync()) readJson(path)! as Json,
  ].where((j) => j['op'] == op).toList();
}

/// The request id of the first card of a held view.
String ridOf(Json view) => '${cardsOf(view).first['id']}';

/// The cards of a held view.
List<Json> cardsOf(Json view) => (view['requests']! as List).cast<Json>();

/// The names of the stored images of [did].
List<String> assetsOf(Store store, String did) => [
  for (final a in store.listAssets(did)) '${a['name']}',
];
