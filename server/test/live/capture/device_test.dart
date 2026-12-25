/// `"device": "phone"` in real chromium: the page sees an iPhone (agent,
/// touch, 390 CSS px), the PNG is 1170x2532.
@Tags(['live'])
library;

import 'package:test/test.dart';

import 'pngread.dart';
import 'support.dart';

void main() {
  final site = useSite();

  for (final (device, seen, size) in [
    ('phone', 'telefon 390', (1170, 2532)),
    (null, 'komputer 1280', (2560, 1600)),
  ]) {
    test('the page sees the device, the shot has its size ($seen)', () async {
      final rig = newRig();
      final (status, body) = await rig.service.capture(rig.draft, {
        'url': '${site().base}/device/screen.html',
        'name': 'screen',
        'steps': [
          {'wait': seen},
          {
            'shot': {
              'name': 'screen-${device ?? 'desktop'}',
              'highlight': 'Zgłoś prawo do tej firmy',
            },
          },
        ],
        'device': ?device,
      });
      expect(status, 200, reason: '$body');
      final shot = (body['shots']! as List).first as Map;
      final image = decode(asset(rig, shot['asset']));
      expect((image.width, image.height), size);
    });
  }

  // kuhy, 2026-12-04: a bot wall refused the capture for its HeadlessChrome
  // agent.
  test('the desktop agent does not say headless', () async {
    final rig = newRig();
    final (status, body) = await rig.service.capture(rig.draft, {
      'url': '${site().base}/device/agent.html',
      'name': 'agent',
      'steps': [
        {'wait': 'agent: zwykły Chrome'},
        {
          'shot': {'name': 'agent', 'highlight': 'agent: zwykły Chrome'},
        },
      ],
    });
    expect(status, 200, reason: '$body');
  });
}
