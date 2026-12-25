/// Several labelled marks in real chromium: a box and a circle, each with its
/// arrow and label badge.
@Tags(['live'])
library;

import 'package:test/test.dart';

import 'support.dart';
import 'walk_support.dart';

void main() {
  final site = useSite();

  test('a box and a circle each get an arrow and a label', () async {
    final rig = newRig();
    final (status, body) = await capture(rig, {
      'url': '${site().base}/marks/profile.html',
      'name': 'profile',
      'steps': [
        {
          'shot': {
            'name': 'profile-marks',
            'highlight': [
              {'at': 'Edytuj profil', 'label': '1'},
              {'at': 'Zdjęcia', 'label': '2', 'shape': 'circle'},
            ],
          },
        },
      ],
    });
    expect(status, 200, reason: '$body');
    final png = asset(rig, shotsOf(body).first['asset']);
    // The box around "Edytuj profil".
    expect(framed(png, (100, 100, 300, 140)), greaterThan(1500));
    // The circle: red on the ellipse left and right of "Zdjęcia", none inside
    // the button.
    expect(share(png, (860, 500, 905, 540), red), greaterThan(200));
    expect(share(png, (1055, 500, 1100, 540), red), greaterThan(200));
    expect(share(png, (910, 505, 1050, 535), red), 0);
    // The badges: solid red blocks at the arrows' tails.
    expect(share(png, (414, 254, 440, 270), red), greaterThan(500));
    expect(share(png, (700, 330, 790, 400), red), greaterThan(1500));
  });
}
