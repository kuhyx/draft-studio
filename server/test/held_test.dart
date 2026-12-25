/// Held answers: permission, login and busy holds, grant chains, deny, expiry,
/// collection (Python's `tests/test_held.py`).
library;

import 'dart:io';

import 'package:draft_studio_server/src/apiutil.dart';
import 'package:draft_studio_server/src/capture/errors.dart';
import 'package:draft_studio_server/src/held.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/storebase.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/held_rig.dart';

const _expired = [
  {'key': 'shot-1', 'reason': 'expired'},
];

/// The draft's one hold failed because its request expired; nothing released.
Future<void> _isExpired(Rig rig, String did) async {
  final listing = await rig.listing(did);
  expect(listing['released'], isEmpty);
  expect(((listing['held']! as List).single as Json)['failed'], _expired);
}

String _replacement(List<Json> released) =>
    released.single['replacement']! as String;

void main() {
  late Rig rig;
  setUp(() => rig = Rig());

  test('permission holds, then a grant releases with the image', () async {
    final (did, h) = await rig.hold();
    expect(
      [h['kind'], h['from'], h['to'], h['login'], h['busy']],
      ['proposal', 0, save.length, <String>[], false],
    );
    final req = cardsOf(h).single;
    expect([req['reason'], req['draftId']], ['request', did]);
    expect([for (final x in await rig.heldOf(did)) x['id']], [h['id']]);
    expect(await rig.releasedOf(did), isEmpty);

    expect((await rig.grant(ridOf(h))).$1, 200);
    final out = (await rig.releasedOf(did)).single;
    final asset = assetsOf(rig.store, did).single;
    expect(out['replacement'], '$save\n\n![Zapisz](assets/$asset)');
    expect(
      [out['id'], out['kind'], out['span'], out['previous'], out['dropped']],
      [h['id'], 'proposal', save, '', <Object?>[]],
    );
    final ids = [h['id'], h['id'], 'f' * 16];
    expect(await rig.api.held(did, {'collect': ids}), {'collected': 1});
    final after = await rig.listing(did);
    expect(after, {'held': <Object?>[], 'released': <Object?>[]});
  });

  test('a grant chain relinks the hold', () async {
    rig.launcher.make = () => ShotPage(['Zapłać'], effects: effects);
    final (did, h) = await rig.hold(pay);
    expect(cardsOf(h).first['reason'], 'deny-list');
    final (status, body) = await rig.grant(ridOf(h));
    final next = body['request']! as Json;
    expect([status, next['reason']], [409, 'request']);
    final again = (await rig.heldOf(did)).single;
    expect([for (final r in cardsOf(again)) r['id']], [next['id']]);
    expect((await rig.grant('${next['id']}')).$1, 200);
    expect(_replacement(await rig.releasedOf(did)), contains('](assets/'));
  });

  test('a deny of a request releases with the image', () async {
    final (did, h) = await rig.hold();
    final (status, body) = await rig.deny(ridOf(h));
    expect(status, 200);
    expect(body['asset'], startsWith('shot-1-'));
    expect((await rig.deny(ridOf(h))).$1, 409); // a second deny: no change
    final out = (await rig.releasedOf(did)).single;
    final asset = assetsOf(rig.store, did).single;
    expect(out['replacement'], '$save\n\n![Zapisz](assets/$asset)');
    expect(out['dropped'], isEmpty);
  });

  test('a deny of a click releases the shot before it', () async {
    rig.launcher.make = () => ShotPage(['Zapłać'], effects: effects);
    final (did, h) = await rig.hold(pay);
    expect(cardsOf(h).first['reason'], 'deny-list');
    expect((await rig.deny(ridOf(h))).$1, 200);
    final out = (await rig.releasedOf(did)).single;
    expect(out['replacement'], contains('](assets/'));
    expect(out['dropped'], isEmpty);
  });

  test('a deny chain relinks the hold to the next request', () async {
    rig.launcher.make = () => ShotPage(['Zapisz', 'Zapłać'], effects: effects);
    final (did, h) = await rig.hold(
      'Otworzyć $url i kliknąć „Zapisz”, potem „Zapłać”.',
    );
    final first = cardsOf(h).single;
    expect(first['detail'], 'POST ${url}api/save');
    final (status, out) = await rig.deny('${first['id']}');
    final next = out['request']! as Json; // the save call no longer asks
    expect([status, next['reason']], [409, 'deny-list']);
    final again = (await rig.heldOf(did)).single;
    expect([for (final r in cardsOf(again)) r['id']], [next['id']]);
  });

  test('a login hold is retried after the login', () async {
    rig.launcher.make = () => ShotPage(['Zapisz'])..password = true;
    final (did, h) = await rig.hold();
    expect(h['requests'], isEmpty);
    expect(h['login'], ['https://panel.example']);
    rig.launcher.make = () => ShotPage(['Zapisz']);
    final listing = await rig.api.held(did, {'retry': h['id']});
    expect(listing['held'], isEmpty);
    expect(
      _replacement((listing['released']! as List).cast<Json>()),
      contains('](assets/'),
    );
    final runs = rig.launcher.runs;
    await rig.api.held(did, {'retry': h['id']}); // released: nothing to do
    expect(rig.launcher.runs, runs);
    await expectLater(
      rig.api.held(did, {'retry': '0' * 16}),
      throwsA(isA<ApiError>().having((e) => '$e', 'code', 'not-found')),
    );
    for (final body in <Json>[
      {'what': 1},
      {
        'collect': [1],
      },
    ]) {
      await expectLater(
        rig.api.held(did, body),
        throwsA(isA<ApiError>().having((e) => '$e', 'code', 'bad-held')),
      );
    }
  });

  test('a busy profile holds instead of dropping', () async {
    rig.launcher.make = ProfileBusy.new;
    final (did, h) = await rig.hold();
    expect(h['busy'], isTrue);
    rig.launcher.make = () => ShotPage(['Zapisz']);
    final listing = await rig.api.held(did, {'retry': h['id']});
    expect(
      _replacement((listing['released']! as List).cast<Json>()),
      contains('](assets/'),
    );
  });

  test('a grant on a busy profile keeps the hold', () async {
    final (did, h) = await rig.hold();
    rig.launcher.held = true;
    final (status, body) = await rig.grant(ridOf(h));
    expect(status, 409);
    expect(body, {'error': 'profile-busy'});
    final again = (await rig.heldOf(did)).single;
    expect([again['id'], ridOf(again)], [h['id'], ridOf(h)]);
  });

  test('a spent grant on a busy profile waits for a retry', () async {
    final (did, h) = await rig.hold();
    // Chromium refuses after the grant was claimed.
    rig.launcher.make = ProfileBusy.new;
    final (status, body) = await rig.grant(ridOf(h));
    expect(status, 409);
    expect(body, {'error': 'profile-busy'});
    final again = (await rig.heldOf(did)).single;
    expect(again['busy'], isTrue);
    expect(again['requests'], isEmpty);
  });

  test('expired requests and old holds release', () async {
    var (did, h) = await rig.hold();
    File(p.join(rig.data, 'captures', '${ridOf(h)}.json')).deleteSync();
    await _isExpired(rig, did);

    // A denied request was re-run: it never drops a line by itself.
    (did, h) = await rig.hold();
    rig.api.captures.pending.deny(ridOf(h));
    expect([for (final x in await rig.heldOf(did)) x['id']], [h['id']]);

    (did, h) = await rig.hold();
    final path = p.join(rig.data, 'drafts', did, 'held', '${h['id']}.json');
    writeJson(path, {...readJson(path)! as Json, 'created': 0});
    await _isExpired(rig, did);
    // A failed hold stays until kuhy retries or dismisses it, however old.
    await _isExpired(rig, did);
  });

  test('a grant for a pruned request drops the line', () async {
    final (did, h) = await rig.hold();
    File(p.join(rig.data, 'captures', '${ridOf(h)}.json')).deleteSync();
    final (status, body) = await rig.grant(ridOf(h));
    expect(status, 404);
    expect(body, {'error': 'not-found'});
    await _isExpired(rig, did);
  });

  test('a re-run after a grant may need a fix', () async {
    rig.launcher.make = () => ShotPage(['Zapłać'], effects: effects);
    final (did, h) = await rig.hold(pay);
    rig.launcher.make = () => ShotPage(['Zaplac']);
    final (status, body) = await rig.grant(ridOf(h));
    expect([status, body['error']], [422, 'no-target']);
    // Fixed to „Zaplac”, which the deny-list stops again.
    final again = (await rig.heldOf(did)).single;
    expect(cardsOf(again).first['stepText'], 'Zaplac');
  });

  test('a first draft is held and saved on release', () async {
    final did = '${rig.store.create('mail')['id']}';
    final body = await rig.api.brief(did, {'brief': '[noq] [shot] $save'});
    final view = body['held']! as Json;
    expect([view['kind'], view['from']], ['draft', null]);
    String phase() => '${(rig.store.get(did)['meta']! as Json)['phase']}';
    expect(phase(), isNot('editing'));
    expect((await rig.grant(ridOf(view))).$1, 200);
    final out = (await rig.releasedOf(did)).single;
    final state = rig.store.get(did);
    expect(out['kind'], 'draft');
    expect((out['state']! as Json)['text'], state['text']);
    expect(phase(), 'editing');
    expect(state['text'], contains('](assets/'));
    expect((state['meta']! as Json)['subject'], isNotEmpty);
  });

  test('held routes need a draft', () async {
    await expectLater(rig.listing('nosuch'), throwsA(isA<DraftNotFound>()));
  });

  test('every request shares one held lock per store', () {
    expect(HeldStore(rig.store).lock, same(HeldStore(rig.store).lock));
  });
}
