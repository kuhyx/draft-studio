/// `tests/e2e/test_walk_card.py`: kuhy's walkthrough from the editor. The change
/// asked on his guide holds on ONE card (the impersonation POST on the shares
/// page); one allow lands the proposal with every screenshot. Fake Claude
/// `[walk]`, real headless chromium against the loopback mimic of kuhy's
/// cyber_Folks flow (test/live/capture/site/walk).
@Tags(['live'])
library;

import '../capture/support.dart' show Site;
import 'cardenv.dart';

const _row = 'GABINET PSYCHOLOGICZNY ANNA LEŚNIAK-JARECKA';

void main() {
  final env = useEnv();
  late Site site;
  setUpAll(() async => site = await Site.start());
  tearDownAll(() async => await site.close());

  test('one allow on the card lands every shot of the walk', () async {
    final e = env();
    final Env(:b, :server) = e;
    // kuhy's login on the mimic.
    final made = await server.post('/api/drafts', {'kind': 'text'});
    final seed = (made! as Draft)['id']! as String;
    final seeded = await server.post('/api/drafts/$seed/capture', {
      'url': '${site.base}/session.html?start',
      'name': 'seed',
      'steps': [
        {'wait': 'Sesja aktywna'},
      ],
    });
    expect(seeded! as Draft, contains('asset'));

    final guide =
        '1. Otworzyć ${site.base}/walk/login.html.\n'
        '2. Kliknąć „Domeny” w „Twoje usługi”.\n'
        '3. Kliknąć ⋮ w „kaliszpsycholog.pl”.\n'
        '4. Kliknąć „Odnów”.';
    final id = await heldDraft(
      e,
      guide,
      '[walk] ${site.base}/walk/shares.html „ZALOGUJ JAKO” w „$_row”',
    );
    final listing = (await server.get('/api/drafts/$id/held'))! as Draft;
    final [hold as Draft] = listing['held']! as List<Object?>;
    final [request as Draft] = hold['requests']! as List<Object?>;
    expect(request['detail'], 'POST ${site.base}/api/impersonate?id=08245109');
    expect(await b.all(label: '#held-', contains: true), hasLength(1));
    await shoot(e, 'walk-card');

    await decideCard(e, 'allow');
    await b.wait(
      "JSON.parse(document.body.dataset.hunks ?? '[]')"
      ' .some(p => p.hunks.length > 0)',
      timeout: 50,
      what: 'released proposal shown',
    );
    final inserted = (await e.inserts()).join('|');
    expect(
      [for (var n = 1; n <= 4; n++) inserted.contains('(assets/shot-$n-')],
      [true, true, true, true],
      reason: inserted,
    );
    expect(inserted, isNot(contains('IMG')));
    expect(inserted, isNot(contains('ZALOGUJ')));
    await b.wait('!document.body.dataset.held', what: 'card gone');
    await b.gone('#held-${hold['id']}');
    expect(await b.all(label: '#held-', contains: true), isEmpty);
    expect(site.count('POST /api/impersonate?id=08245109'), 1);
    expect(site.count('POST /api/end-share'), 0);
    expect(site.count('POST /api/renew'), 0);
  });
}
