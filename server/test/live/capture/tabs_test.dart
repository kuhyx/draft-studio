/// Capture against real headless chromium: following the tab a click opens.
@Tags(['live'])
library;

import 'package:draft_studio_server/src/json.dart';
import 'package:test/test.dart';

import 'pngread.dart';
import 'support.dart';

void main() {
  final site = useSite();

  for (final (id, opener) in [
    ('window-open', 'Otwórz kartę'),
    ('target-blank', 'Karta w linku'),
  ]) {
    test('follows the tab a click opens ($id)', () async {
      final rig = newRig();
      final (status, body) = await rig.service.capture(rig.draft, {
        'url': '${site().base}/tabs.html',
        'name': 'tab',
        'steps': [
          {'click': opener},
          {'click': 'Pokaż kod'},
          {'wait': 'Kod widoczny'},
        ],
        'highlight': 'Pokaż kod',
      });
      expect(status, 200, reason: '$body');
      final png = asset(rig, body['asset']);
      final (width, height, red) = redPixels(png);
      // The followed tab gets the same viewport.
      expect((width, height), (2560, 1600));
      expect(red, greaterThan(3000));
      // The new tab is in the shot, not the opener.
      expect(greenShare(png), greaterThan(0.5));
    });
  }

  test("a followed tab's requests are blocked, then granted", () async {
    final rig = newRig();
    final (status, body) = await rig.service.capture(rig.draft, {
      'url': '${site().base}/tabs.html',
      'name': 'tab-save',
      'steps': [
        {'click': 'Otwórz kartę'},
        {'click': 'Zapisz w karcie'},
      ],
    });
    expect((status, body['error']), (409, 'needs-permission'), reason: '$body');
    final req = requestOf(body);
    expect(
      (req['step'], req['reason'], req['detail']),
      (1, 'request', 'POST ${site().base}/api/tab'),
    );
    final id = req['id']! as String;
    final shot = rig.service.pending.shot(id);
    expect(redPixels(shot).$3, greaterThan(3000));
    expect(greenShare(shot), greaterThan(0.5));
    expect(site().count('POST /api/tab'), 0);
    expect((await rig.service.grant(id)).$1, 200);
    expect(site().count('POST /api/tab'), 1);
  });

  test('a followed tab keeps deny list, submit block and login', () async {
    final rig = newRig();
    Future<(int, Json)> capture(List<String> steps) =>
        rig.service.capture(rig.draft, {
          'url': '${site().base}/tabs.html',
          'name': 'tab-rules',
          'steps': [
            for (final s in steps) {'click': s},
          ],
        });

    var (status, body) = await capture(['Otwórz kartę', 'Zapłać w karcie']);
    expect(status, 409, reason: '$body');
    var req = requestOf(body);
    expect((req['reason'], req['detail']), ('deny-list', 'zaplac'));
    (status, body) = await capture(['Otwórz kartę', 'Wyślij skryptem']);
    expect(status, 409, reason: '$body');
    req = requestOf(body);
    expect(
      (req['reason'], req['detail']),
      ('form-submit', 'SUBMIT ${site().base}/tab-form'),
    );
    (status, body) = await capture(['Zaloguj w karcie']);
    expect(
      (status, body['error'], body['origin']),
      (409, 'login-required', site().base),
    );
    expect(site().count('POST /api/tab-pay'), 0);
    expect(site().count('POST /tab-form'), 0);
  });
}
