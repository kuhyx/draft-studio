/// A replayed job lands exactly once: brief, intake and propose, also after a
/// crash right after the save (Python's `tests/test_landing.py`; the two store
/// cases are in `store_test`).
library;

import 'dart:io';

import 'package:draft_studio_server/src/api.dart';
import 'package:draft_studio_server/src/capture/service.dart';
import 'package:draft_studio_server/src/gmail.dart';
import 'package:draft_studio_server/src/held.dart';
import 'package:draft_studio_server/src/jobs.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/proposalapi.dart' as proposalapi;
import 'package:draft_studio_server/src/store.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/held_rig.dart';

/// The server's death.
class _Died extends Error;

/// A store whose server dies right after a job's write: the save that notes the
/// job, or the history line of a proposal that landed.
class _Dying extends Store {
  new(super.root);

  @override
  Json save(
    String draftId,
    Json patch, {
    String kind = 'edit',
    int? base,
    bool remap = true,
    String? job,
  }) {
    final out = super.save(
      draftId,
      patch,
      kind: kind,
      base: base,
      remap: remap,
      job: job,
    );
    if (job != null) throw _Died();
    return out;
  }

  @override
  void append(String path, Json entry) {
    if (entry['type'] == 'proposal') throw _Died();
    super.append(path, entry);
  }
}

/// Leaves the job files as a server killed mid-job would: running.
void _revive(Rig rig) {
  for (final folder in Directory(p.join(rig.data, 'jobs')).listSync()) {
    final file = p.join(folder.path, 'job.json');
    final job = readJson(file)! as Json;
    File(file)
        .writeAsStringSync(encode({...job, 'status': 'running', 'error': ''}));
  }
}

/// A propose job that did its work and died before it was marked done.
Future<void> _proposeAndDie(Rig rig, String did, Json body) async {
  await rig.api.d.jobs!.run('propose', did, body, () async {
    await rig.api.propose(did, body);
  });
  _revive(rig);
}

/// Runs [op] as a job until it has written its answer, dies, then boots the
/// next server, which replays it.
Future<void> _runAndDie(Rig rig, String op, String did, Json body) async {
  final store = _Dying(rig.data);
  final api = Api(
    Deps(
      store: store,
      claude: rig.claude,
      gmail: FakeGmail(p.join(rig.data, 'gmail-fake.json')),
      dist: rig.data,
      locales: rig.data,
      build: 'b1',
      jobs: Jobs(rig.data),
    ),
    CaptureService(store, launcher: FakeLauncher()),
  );
  await expectLater(
    api.d.jobs!.run(
      op,
      did,
      body,
      () => switch (op) {
        'brief' => api.brief(did, body),
        'intake' => api.intake(did, body),
        _ => api.propose(did, body),
      },
    ),
    throwsA(isA<_Died>()),
  );
  _revive(rig);
  await rig.restart();
  expect([for (final j in rig.jobsOf(op)) j['status']], everyElement('done'));
}

String _newDraft(Rig rig, [String text = 'one two three four']) {
  final did = '${rig.store.create('text')['id']}';
  rig.store.save(did, {'text': text});
  return did;
}

List<Json> _kinds(Rig rig, String did, String kind) => [
  for (final h in rig.store.history(did))
    if (h['type'] == kind) h,
];

Json _meta(Rig rig, String did) => rig.store.get(did)['meta']! as Json;

List<Json> _proposals(Rig rig, String did) =>
    (rig.store.get(did)['proposals']! as List).cast<Json>();

const Json _shout = {
  'text': 'one two three four',
  'from': 0,
  'to': 3,
  'instruction': 'shout',
};

void main() {
  late Rig rig;
  setUp(() => rig = Rig(jobs: true));

  test('a held answer is found by its job', () async {
    final (did, first) = await rig.hold();
    final store = HeldStore(rig.store);
    expect(store.byJob(did, 'nojob'), isNull);
    store.put({...store.get(did, '${first['id']}'), 'job': 'j9'});
    expect(store.byJob(did, 'j9')!['id'], first['id']);
  });

  test('a brief that asked its questions does not ask again', () async {
    final did = _newDraft(rig);
    await _runAndDie(rig, 'brief', did, {'brief': 'Mail to the owner'});
    expect(_meta(rig, did)['intake'], hasLength(2));
    expect(_kinds(rig, did, 'intake'), hasLength(1));
    expect(_kinds(rig, did, 'brief'), hasLength(1));
  });

  test('a brief that wrote the first draft does not write it again', () async {
    final did = _newDraft(rig);
    await _runAndDie(rig, 'brief', did, {'brief': 'Mail to the owner [noq]'});
    expect(_kinds(rig, did, 'draft'), hasLength(1));
    expect(_meta(rig, did)['phase'], 'editing');
  });

  test("a replayed intake leaves the next round's questions open", () async {
    final did = _newDraft(rig);
    await rig.api.brief(did, {'brief': 'Mail [2rounds]'});
    await _runAndDie(rig, 'intake', did, {
      'answers': ['alpha', 'beta'],
    });
    final items = (_meta(rig, did)['intake']! as List).cast<Json>();
    expect(
      [for (final i in items) (i['a'], i['round'])],
      [('alpha', 0), ('beta', 0), (null, 1)],
    );
    // The brief's round, the answers, the next round.
    expect(_kinds(rig, did, 'intake'), hasLength(3));
  });

  test('a replayed propose lands one proposal', () async {
    final did = _newDraft(rig);
    await _runAndDie(rig, 'propose', did, _shout);
    expect(_proposals(rig, did).single['replacement'], 'ONE');
    // The history line is written after the landing: a death in between loses
    // it, never doubles it.
    expect(_kinds(rig, did, 'proposal').length, lessThanOrEqualTo(1));
  });

  test('a proposal kuhy rejected does not come back', () async {
    final did = _newDraft(rig);
    await _proposeAndDie(rig, did, _shout);
    final pid = _proposals(rig, did).single['id']! as int;
    proposalapi.resolve(rig.store, did, pid, 'reject', <String, Object?>{});
    await rig.restart();
    expect(_proposals(rig, did), isEmpty);
  });

  test('a replayed propose finds its held answer', () async {
    final did = _newDraft(rig, save);
    await _proposeAndDie(rig, did, {
      'text': save,
      'from': 0,
      'to': save.length,
      'instruction': '[shot]',
    });
    await rig.restart();
    expect(HeldStore(rig.store).list(did), hasLength(1));
  });
}
