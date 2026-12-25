import 'package:draft_studio_app/src/site/site_drafts.dart';
import 'package:draft_studio_app/src/site/site_sample.dart';
import 'package:draft_studio_app/src/site/site_store.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:flutter_test/flutter_test.dart';

Matcher _refused(String code) =>
    throwsA(isA<SiteError>().having((e) => e.code, 'code', code));

void main() {
  late MemoryStore store;
  late List<String> changed;
  late SiteDrafts drafts;
  var clock = 0.0;

  setUp(() {
    store = MemoryStore();
    changed = [];
    drafts = SiteDrafts(
      store,
      now: () => ++clock,
      changed: changed.add,
      sample: (ts) => sampleRecord('en-GB', ts),
    );
  });

  test('a new store gets the sample once', () async {
    final first = await drafts.list();
    expect(first.single['id'], sampleId);
    expect(first.single['preview'], startsWith('Hi all,'));
    await drafts.remove(sampleId);
    final again = SiteDrafts(
      store,
      now: () => 1,
      changed: changed.add,
      sample: (ts) => sampleRecord('en', ts),
    );
    expect(await again.list(), isEmpty);
    expect(await store.get('trash:$sampleId'), isNotNull);
    expect(changed, [sampleId]);
    await expectLater(again.read(sampleId), _refused('not-found'));
  });

  test('the sample follows the language and has a pending change', () {
    final pl = sampleRecord('PL-pl', 1);
    expect((pl['meta']! as Json)['lang'], 'pl');
    expect(pl['text'], startsWith('Cześć'));
    final list = (pl['prop']! as Json)['list']! as List<Object?>;
    expect(list, hasLength(1));
  });

  test('create refuses another kind, and lists newest first', () async {
    await expectLater(drafts.create('a', 'sms'), _refused('bad-kind'));
    final meta = await drafts.create('aaaaaaaaaaaa', 'text');
    expect(meta['phase'], 'brief');
    expect((await drafts.list()).map((m) => m['id']), [
      'aaaaaaaaaaaa',
      sampleId,
    ]);
  });

  test('a preview shows captions and stops at 120', () {
    expect(previewOf('  ![cat](assets/a.png) x'), 'cat x');
    expect(previewOf('a' * 200), 'a' * 120);
  });

  test('save versions only what changed, and refuses stale', () async {
    final state = await drafts.save(sampleId, {'base': 0, 'to': 'a@b.c'});
    expect((state['meta']! as Json)['version'], 1);
    expect(state['proposals'], hasLength(1));
    final same = await drafts.save(sampleId, {'base': 1, 'to': 'a@b.c'});
    expect((same['meta']! as Json)['version'], 1);
    await expectLater(
      drafts.save(sampleId, {'base': 0, 'to': 'x'}),
      _refused('stale'),
    );
    await expectLater(
      drafts.save(sampleId, {'phase': 'approved'}),
      _refused('bad-phase'),
    );
  });

  test('a save drops and revives proposals', () async {
    final before = await drafts.save(sampleId, {});
    final proposal = (before['proposals']! as List<Object?>).single! as Json;
    final dropped = await drafts.save(sampleId, {
      'drop': [proposal['id']],
    });
    expect(dropped['proposals'], isEmpty);
    final revived = await drafts.save(sampleId, {
      'revive': [proposal],
    });
    expect(revived['proposals'], hasLength(1));
  });

  test('approval, and a change takes it back', () async {
    final text = (await drafts.read(sampleId))['text']! as String;
    await expectLater(drafts.approve(sampleId, 'other'), _refused('stale'));
    expect((await drafts.approve(sampleId, text))['approved'], isTrue);
    expect((await drafts.approve(sampleId, text))['approved'], isTrue);
    final edited = await drafts.save(sampleId, {'text': '$text!'});
    expect(edited['approved'], isFalse);
    await drafts.approve(sampleId, '$text!');
    expect((await drafts.unapprove(sampleId))['approved'], isFalse);
    expect((await drafts.unapprove(sampleId))['approved'], isFalse);
  });

  test('approval needs a text phase and every picture', () async {
    await drafts.create('b', 'text');
    await expectLater(drafts.approve('b', ''), _refused('bad-phase'));
    await drafts.save(sampleId, {'text': '![](assets/a.png)'});
    await expectLater(
      drafts.approve(sampleId, '![](assets/a.png)'),
      _refused('missing-asset'),
    );
    await store.put(assetKey(sampleId, 'a.png'), 'data:image/png;base64,AA==');
    expect(await drafts.assets(sampleId), ['a.png']);
    final state = await drafts.approve(sampleId, '![](assets/a.png)');
    expect(state['approved'], isTrue);
  });

  test('restore brings an old version back and says from where', () async {
    final first = (await drafts.read(sampleId))['text']! as String;
    await drafts.save(sampleId, {'text': 'new'});
    final state = await drafts.restore(sampleId, 0);
    expect(state['text'], first);
    var history = (await drafts.read(sampleId))['history']! as List<Object?>;
    expect(history.last, containsPair('from', 0));
    expect(history.last, containsPair('type', 'restore'));
    await drafts.restore(sampleId, 0);
    history = (await drafts.read(sampleId))['history']! as List<Object?>;
    expect(history, hasLength(3));
    await expectLater(drafts.restore(sampleId, 9), _refused('no-version'));
  });
}
