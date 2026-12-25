/// A walk that names the login URL of a single-page panel, on real headless
/// chromium.
///
/// The panel keeps its login in localStorage and renders its login route for a
/// moment before it redirects a logged-in session client-side
/// (site/spa/index.html). A session walk must not start on that route, and
/// must not take the moment for a login stop.
@Tags(['live'])
library;

import 'package:draft_studio_server/src/json.dart';
import 'package:test/test.dart';

import 'login_window.dart';
import 'support.dart';
import 'walk_support.dart';

const Json _dash = {
  'shot': {'name': 'dash', 'highlight': null},
};

void main() {
  final site = useSite();

  String loginUrl() => '${site().base}/spa/security/login';

  // What a held plan holds: the session start is the login URL, the first shot
  // a logged-out one.
  Json walk() => {
    'url': loginUrl(),
    'name': 'guide',
    'steps': [
      {
        'shot': {
          'name': 'login',
          'highlight': null,
          'fresh': true,
          'url': loginUrl(),
        },
      },
      {'goto': '${site().base}/spa/dashboard'},
      {'wait': 'Domeny'},
      _dash,
    ],
  };

  Future<Rig> loggedIn() async {
    final rig = newRig();
    final window = Window(site(), rig, path: '/spa/', settle: 0.5, unseen: 3);
    await window.kuhy(spaSubmit);
    expect(await window.finished(), 'logged-in');
    return rig;
  }

  test('a logged-in walk from the login URL gets its shots', () async {
    final rig = await loggedIn();
    final (status, body) = await capture(rig, walk());
    expect(status, 200, reason: '$body');
  });

  test('a login route that redirects itself is no login stop', () async {
    final rig = await loggedIn();
    // The redirect comes after the 1.5 s route render.
    final (status, body) = await capture(rig, {
      'url': loginUrl(),
      'name': 'p',
      'steps': [
        {'wait': 'Domeny'},
      ],
    });
    expect(status, 200, reason: '$body');
  });

  test('a logged-out walk from the login URL needs the login', () async {
    final rig = newRig();
    final (status, body) = await capture(rig, walk());
    expect(
      (status, body['error'], body['origin']),
      (409, 'login-required', site().base),
    );
  });
}
