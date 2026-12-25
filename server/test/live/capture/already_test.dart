/// A re-run that starts already switched (cyber_Folks keeps an impersonation
/// for an hour).
///
/// The mimic's "log in as" button sets a server-side flag; from then on its
/// shares page is the owner's view (no button) and its root the dashboard. The
/// second run must skip the click and still shoot all.
@Tags(['live'])
library;

import 'package:draft_studio_server/src/json.dart';
import 'package:test/test.dart';

import 'support.dart';
import 'walk_support.dart';

const _names = ['login', 'dashboard', 'domains'];
const _switch = 'POST /api/switch?id=08245109';

void main() {
  final site = useSite();

  Json walk() => {
    'url': '${site().base}/already/shares.html',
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
      {'wait': 'Domeny'},
      {
        'shot': {'name': 'dashboard', 'highlight': domeny},
      },
      {'click': domeny},
      {
        'shot': {'name': 'domains', 'highlight': more},
      },
    ],
  };

  test('a second run that starts switched skips the click', () async {
    final rig = newRig();
    await seedSession(rig, site());
    var (status, body) = await capture(rig, walk());
    expect(status, 409, reason: '$body');
    expect(
      requestOf(body)['detail'],
      'POST ${site().base}/api/switch?id=08245109',
    );
    (status, body) = await rig.service.grant(requestId(body));
    expect(status, 200, reason: '$body');
    expect(shotNames(body), _names);
    expect(site().switched, isTrue);
    expect(site().count(_switch), 1);

    // The site is in the owner's view now: no button.
    (status, body) = await capture(rig, walk());
    expect(status, 200, reason: '$body');
    expect(shotNames(body), _names);
    final png = asset(rig, shotsOf(body)[1]['asset']);
    // "Domeny" under "Twoje usługi", on the dashboard.
    expect(framed(png, (40, 200, 200, 230)), greaterThan(1500));
    expect(site().count(_switch), 1); // nothing clicked, nothing sent again
    expect(writesSent(site()), 1);
  });
}
