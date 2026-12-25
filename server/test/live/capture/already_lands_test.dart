/// A skipped "ZALOGUJ JAKO" must leave the walk on the dashboard, not on the
/// shares page (draft 462fb46c512a).
///
/// Like the real panel, the mimic's menu-shares page shows the side menu
/// ("Twoje usługi" > "Domeny") in the owner's view too, so the goal of the
/// click holds right there. The click `lands` "home": the second run opens the
/// origin root (the dashboard) and frames "Domeny" there.
@Tags(['live'])
library;

import 'package:draft_studio_server/src/json.dart';
import 'package:test/test.dart';

import 'support.dart';
import 'walk_support.dart';

// "Domeny" under "Twoje usługi" on walk/dashboard.html.
const Box _onDashboard = (40, 200, 200, 230);
// The side menu's "Domeny" on the shares page.
const Box _onShares = (600, 460, 760, 490);

void main() {
  final site = useSite();

  Json walk() => {
    'url': '${site().base}/already/menu-shares.html',
    'name': 'renew',
    'steps': [
      // Without `lands` (the legacy plan) the frame lands on _onShares: the
      // bug.
      {'click': 'ZALOGUJ JAKO', 'lands': 'home'},
      {'wait': 'Twoje usługi'},
      {
        'shot': {'name': 'dashboard', 'highlight': domeny},
      },
    ],
  };

  test('a skipped click lands where the click would have', () async {
    final rig = newRig();
    await seedSession(rig, site());
    var (status, body) = await capture(rig, walk());
    expect(status, 409, reason: '$body');
    (status, body) = await rig.service.grant(requestId(body));
    expect(status, 200, reason: '$body');
    expect(site().switched, isTrue);

    // Owner's view: no button, the side menu still there.
    (status, body) = await capture(rig, walk());
    expect(status, 200, reason: '$body');
    final png = asset(rig, shotsOf(body).first['asset']);
    expect(
      framed(png, _onShares),
      lessThan(200),
      reason: 'the shot was taken on the shares page',
    );
    expect(framed(png, _onDashboard), greaterThan(1500));
    expect(writesSent(site()), 1);
  });
}
