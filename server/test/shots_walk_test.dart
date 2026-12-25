/// Claude's walkthrough through propose: one run, one grant, four shots
/// (Python's `tests/test_shots_walk.py`).
library;

import 'package:draft_studio_server/src/held.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:test/test.dart';

import 'support/held_rig.dart';
import 'support/walk_page.dart';
import 'support/web_rig.dart';

List<Json> _all(String reason) => [
  for (final k in keys) {'key': k, 'reason': reason},
];

List<Object?> _stepsOf(Json capture) => capture['steps']! as List<Object?>;

void main() {
  test('the walk holds once, then lands every image in order', () async {
    final (web, did, reply) = await startWalk(walk());
    expect(reply.$1, 202);
    final req = cardsOf(reply.$2['held']! as Json).single;
    expect(
      (req['step'], req['detail']),
      (1, 'POST https://panel.example/api/impersonate'),
    );
    expect((await web.grant(req['id'])).$1, 200);
    final out = (await web.releasedOf(did)).single;
    expect(out['dropped'], isEmpty);
    expect(out['replacement'], isNot(contains('IMG')));
    expect(imagesOf(web, did, out['replacement']), keys);
    expect(out['replacement'], contains('![Domains](assets/domains-'));
    expect(web.launcher.runs, 2);
    expect(await web.pending(), isEmpty);
  });

  test('an invented goto drops the whole walk unopened', () async {
    final captures = walk();
    _stepsOf(captures[2]).insert(0, <String, Object?>{
      'kind': 'goto',
      ...aim('https://panel.example/invented'),
    });
    final (web, did, reply) = await startWalk(captures);
    expect(web.failedHold(did, reply), _all('url'));
    expect(web.launcher.runs, 0);
    expect(assetsOf(web.app.store, did), isEmpty);
  });

  final malformed = <String, void Function(List<Json>)>{
    'one bad capture': (c) => c[1]['steps'] = 'x',
    'two start URLs': (c) => c[2]['url'] = 'https://panel.example/other',
    'a fresh shot takes no clicks': (c) => c[0]['steps'] = [click('Domeny')],
    'a click with no aim': (c) => _stepsOf(c[1]).add(click('')),
  };
  for (final MapEntry(key: name, value: spoil) in malformed.entries) {
    test('a malformed walk drops whole: $name', () async {
      final captures = walk();
      spoil(captures);
      final (web, did, reply) = await startWalk(captures);
      expect(web.failedHold(did, reply), _all('bad-spec'));
      expect(web.launcher.runs, 0);
    });
  }

  test('a walk behind a login is held and retried as one run', () async {
    final pages = [Owner(password: true), Owner(password: true), Owner()];
    final (web, did, reply) = await startWalk(walk(), () => pages.removeAt(0));
    expect(reply.$1, 202);
    final view = reply.$2['held']! as Json;
    expect(view['login'], ['https://panel.example']);
    var listing = await web.retry(did, view['id']);
    var one = (listing['held']! as List).first as Json;
    expect(one['login'], ['https://panel.example']);
    expect(web.launcher.runs, 2);
    listing = await web.retry(did, view['id']);
    one = (listing['held']! as List).first as Json;
    expect(cardsOf(one).first['step'], 1);
    expect(web.launcher.runs, 3);
  });

  test('a missed click is fixed on its own shot, the walk reruns', () async {
    final captures = walk();
    // A typo in the text: a click on the highlighted text would follow the
    // highlight (walks.dart `align`).
    captures[2]['steps'] = [click('Domenny', within: 'Twoje usługi')];
    final asked = <(Object?, Object?)>[];
    final web = await Web.start(make: Owner.new);
    web.claude
      ..onRewrite = replyOf(captures)
      ..onError = (capture, error) {
        asked.add((capture['key'], error['step']));
        return {
          ...capture,
          'steps': [click('Domeny', within: 'Twoje usługi')],
        };
      };
    final did = web.textDraft(guide);
    final reply = await web.propose(did, guide, askWalk);
    final (status, _) = await web.grant(cardOf(reply));
    expect(status, 422);
    expect(asked, [('domains', 0)]);
    // The fix run reused the impersonation grant: no card.
    final out = await web.landed(did);
    expect(await web.pending(), isEmpty);
    expect(imagesOf(web, did, out['replacement']), keys);
    expect(web.launcher.runs, 3);
  });

  test('a missed highlight names its shot with no step', () async {
    final captures = walk().sublist(0, 3);
    captures[2]['highlight'] = aim('', 'button', 'inna-domena.pl');
    final asked = <(Object?, Object?)>[];
    final web = await Web.start(make: Owner.new);
    web.claude
      ..onRewrite = replyOf(captures)
      ..onError = (capture, error) {
        asked.add((capture['key'], error['step']));
        return {'bad': 1};
      };
    final did = web.textDraft(guide);
    await web.grant(cardOf(await web.propose(did, guide, askWalk)));
    // The shots before the missed one land.
    final out = (await web.releasedOf(did)).single;
    expect(asked, [('domains', null)]);
    expect(imagesOf(web, did, out['replacement']), ['login', 'dashboard']);
    expect(
      {
        for (final d in (out['dropped']! as List).cast<Json>())
          d['key']: d['reason'],
      },
      {'domains': 'no-target', 'menu': 'no-request'},
    );
  });

  test('an empty shots reply drops every slot without images', () async {
    final rig = Rig();
    rig.claude.onRewrite = replyOf(walk());
    rig.service.onCapture = () =>
        (200, <String, Object?>{'shots': <Object?>[]});
    final did = rig.textDraft(guide);
    final body = await rig.propose(did, null, askWalk);
    expect((body['held']! as Json)['failed'], _all('not-shot'));
    expect(rig.store.get(did)['proposals'], isEmpty);
    expect(assetsOf(rig.store, did), isEmpty);
  });

  test('a fresh capture outside a walk drops', () async {
    final alone = cap('login', [], aim(), fresh: true, url: login, walk: '');
    final (web, did, reply) = await startWalk([alone]);
    expect(
      web.failedHold(did, reply),
      contains(equals({'key': 'login', 'reason': 'bad-spec'})),
    );
    expect(web.launcher.runs, 0);
  });

  test('a held record from before walks still releases', () async {
    final web = await Web.start(
      make: () => ShotPage(['Zapisz'], effects: effects),
    );
    final did = web.textDraft(save);
    final (_, body) = await web.propose(did, save);
    final view = body['held']! as Json;
    final store = HeldStore(web.app.store);
    final rec = store.get(did, '${view['id']}')..remove('walks');
    ((rec['shots']! as Json)['shot-1']! as Json)['shot'] = <String, Object?>{
      'key': 'shot-1',
      'url': url,
      'steps': [
        {'kind': 'click', 'text': 'Zapisz'},
      ],
      'highlight': 'Zapisz',
      'alt': 'Zapisz',
    };
    store.put(rec);
    expect((await web.grant(ridOf(view))).$1, 200);
    final out = (await web.releasedOf(did)).single;
    expect(out['replacement'], startsWith('$save\n\n![Zapisz](assets/shot-1-'));
  });

  test("the fake walk reads the guide and kuhy's setup", () async {
    final web = await Web.start(make: Owner.new);
    const text =
        '1. Otworzyć $login.\n2. Kliknąć „Domeny” w „Twoje usługi”.\n'
        '3. Kliknąć ⋮ w „kaliszpsycholog.pl”.\nBez kroku.\n4. „Odnów”.';
    final did = web.textDraft(text);
    final reply = await web.propose(
      did,
      text,
      '[walk] $shares: „ZALOGUJ JAKO” w „GABINET”',
    );
    expect(reply.$1, 202);
    expect((await web.grant(cardOf(reply))).$1, 200);
    final out = (await web.releasedOf(did)).single;
    expect(out['dropped'], isEmpty);
    expect(imagesOf(web, did, out['replacement']), List.filled(4, 'shot'));
    expect(
      out['replacement'],
      contains(')\n\nBez kroku.\n4. „Odnów”.\n\n![shot-4](assets/'),
    );
    final again = await web.propose(did, text, '[walk] no url');
    expect(again.$2['replacement'], text);
  });
}
