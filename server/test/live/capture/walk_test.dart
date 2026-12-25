/// kuhy's cyber_Folks walkthrough on a loopback mimic: one run, one
/// permission, four framed shots.
///
/// Login page (logged out), shares page (ZALOGUJ JAKO posts, then the owner's
/// view; ZAKOŃCZ UDOSTĘPNIANIE must never be clicked), dashboard with two
/// "Domeny" entries, domains table with an icon-only "⋮" opening a menu with
/// "Odnów".
@Tags(['live'])
library;

import 'package:draft_studio_server/src/json.dart';
import 'package:test/test.dart';

import 'support.dart';
import 'walk_support.dart';

bool _blue(int r, int g, int b) => r == 30 && g == 60 && b == 200;

bool _yellow(int r, int g, int b) => r == 250 && g == 220 && b == 0;

void main() {
  final site = useSite();

  Json walk() => {
    'url': '${site().base}/walk/shares.html',
    'name': 'renew',
    'steps': [
      {
        'shot': {
          'name': 'login',
          'fresh': true,
          'url': '${site().base}/walk/login.html',
        },
      },
      {
        'click': {'text': 'ZALOGUJ JAKO', 'within': row},
      },
      {
        'shot': {'name': 'dashboard', 'highlight': domeny},
      },
      {'click': domeny},
      {
        'shot': {'name': 'domains', 'highlight': more},
      },
      {'click': more},
      {
        'shot': {'name': 'menu', 'highlight': 'Odnów'},
      },
    ],
  };

  test('the walkthrough needs one grant and shows the owner view', () async {
    final rig = newRig();
    await seedSession(rig, site());
    var (status, body) = await capture(rig, walk());
    expect(status, 409, reason: '$body');
    expect(requestOf(body)['reason'], 'request');
    expect(
      requestOf(body)['detail'],
      'POST ${site().base}/api/impersonate?id=08245109',
    );
    final pending = rig.service.listPending().$2['requests']! as List;
    expect([for (final r in pending) (r as Json)['id']], [requestId(body)]);
    (status, body) = await rig.service.grant(requestId(body));
    expect(status, 200, reason: '$body');
    expect(shotNames(body), ['login', 'dashboard', 'domains', 'menu']);
    final shots = {
      for (final s in shotsOf(body)) s['name']: asset(rig, s['asset']),
    };

    final login = shots['login']!;
    expect(share(login, (300, 600, 1200, 780), _blue), greaterThan(300000));
    final dashboard = shots['dashboard']!;
    expect(share(dashboard, (600, 10, 1200, 50), _yellow), greaterThan(50000));
    // "Domeny" under "Twoje usługi", not the one under "Twoje dane".
    expect(framed(dashboard, (40, 200, 200, 230)), greaterThan(1500));
    expect(framed(dashboard, (40, 500, 200, 530)), 0);
    // The icon-only "⋮" of kaliszpsycholog.pl, not inna-domena.pl's (only
    // the arrow).
    final domains = shots['domains']!;
    expect(framed(domains, (940, 228, 980, 260)), greaterThan(800));
    expect(framed(domains, (940, 168, 980, 200)), lessThan(200));
    expect(framed(shots['menu']!, (760, 300, 960, 332)), greaterThan(1500));

    expect(site().count('POST /api/impersonate?id=08245109'), 1);
    expect(site().count('POST /api/impersonate?id=11111111'), 0);
    for (final key in [
      'GET /beacon/end-share',
      'POST /api/end-share',
      'POST /api/login-beacon',
      'POST /api/renew',
    ]) {
      expect(site().count(key), 0, reason: key);
    }
    expect(writesSent(site()), 1); // exactly one write
    expect(rig.service.listPending().$2['requests'], isEmpty);
    // The logged-out shot left the session alone.
    (status, body) = await capture(rig, {
      'url': '${site().base}/session.html',
      'name': 'still',
      'steps': [
        {'wait': 'Sesja aktywna'},
      ],
    });
    expect(status, 200, reason: '$body');
  });

  test('end share is refused and never clicked', () async {
    final rig = newRig();
    await seedSession(rig, site());
    final (status, body) = await capture(rig, {
      'url': '${site().base}/walk/shares.html',
      'name': 'end',
      'steps': [
        {
          'click': {'text': 'ZAKOŃCZ UDOSTĘPNIANIE', 'within': row},
        },
      ],
    });
    expect(status, 409, reason: '$body');
    expect(requestOf(body)['reason'], 'deny-list');
    expect(requestOf(body)['detail'], 'zakoncz udostepnianie');
    expect(site().count('GET /beacon/end-share'), 0);
    expect(site().count('POST /api/end-share'), 0);
  });

  // Headings and links as siblings: `within` cannot tell the two "Domeny"
  // apart, `nth` can.
  test('flat sidebar scopes are ambiguous and nth picks exactly', () async {
    final rig = newRig();
    Future<(int, Json)> shot(Object highlight) => capture(rig, {
      'url': '${site().base}/walk/flat.html',
      'name': 'flat',
      'steps': [
        {
          'shot': {'name': 'flat', 'highlight': highlight},
        },
      ],
    });

    var (status, body) = await shot(domeny);
    expect(status, 422, reason: '$body');
    expect(
      (body['error'], body['count'], body['step']),
      ('ambiguous-target', 2, 0),
    );
    expect(
      [for (final seen in body['seen']! as List) '$seen'.split(' | ').first],
      ['twoje usługi', 'twoje dane'],
    );
    (status, body) = await shot({'text': 'Domeny', 'within': 'Twoje zakupy'});
    expect(status, 422, reason: '$body');
    expect((body['error'], body['text']), ('no-target', 'Twoje zakupy'));
    (status, body) = await shot({'text': 'Domeny', 'nth': 1});
    expect(status, 200, reason: '$body');
    final png = asset(rig, shotsOf(body).first['asset']);
    expect(framed(png, (40, 200, 200, 230)), greaterThan(1500));
    expect(framed(png, (40, 500, 200, 530)), 0);
  });

  // kuhy's step 1 is a screenshot of the login page: no login-required, no
  // logout, no redirect.
  test('the login page itself is shot logged out', () async {
    final rig = newRig();
    final login = {
      'url': '${site().base}/walk/login.html',
      'name': 'login',
      'steps': [
        {
          'shot': {'name': 'login'},
        },
      ],
    };
    // Logged out, then with the panel's session cookie in the profile.
    for (final seeded in [false, true]) {
      if (seeded) await seedSession(rig, site());
      final (status, body) = await capture(rig, login);
      expect(status, 200, reason: '$body');
      final png = asset(rig, shotsOf(body).first['asset']);
      expect(share(png, (300, 600, 1200, 780), _blue), greaterThan(300000));
    }
    final (status, body) = await capture(rig, {
      'url': '${site().base}/walk/dashboard.html',
      'name': 'd',
      'steps': [
        {
          'shot': {'name': 'd'},
        },
      ],
    });
    // The session survived the logged-out shots.
    expect(status, 200, reason: '$body');
  });
}
