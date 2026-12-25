/// A denied request stays blocked (never sent) and the capture still returns
/// its screenshot.
@Tags(['live'])
library;

import 'package:test/test.dart';

import 'pngread.dart';
import 'support.dart';

void main() {
  final site = useSite();

  test('denied background POSTs are never sent, the shot is taken', () async {
    final rig = newRig();
    final spec = {
      'url': '${site().base}/tracker.html?api=${site().api}',
      'name': 'tracker',
      'steps': [
        {'click': 'Domeny'},
        {'wait': 'Lista domen'},
      ],
      'highlight': 'Lista domen',
    };
    var (status, body) = await rig.service.capture(rig.draft, spec);
    // A starved renderer can run the click handler after the capture went
    // quiet.
    for (var i = 0; i < 2 && status != 409; i++) {
      (status, body) = await rig.service.capture(rig.draft, spec);
    }
    expect((status, body['error']), (409, 'needs-permission'), reason: '$body');
    final req = requestOf(body);
    expect(req['reason'], 'request');
    final id = req['id']! as String;
    (status, body) = await rig.service.deny(id);
    expect(status, 200, reason: '$body');
    // The highlight is drawn.
    expect(redPixels(asset(rig, body['asset'])).$3, greaterThan(3000));
    expect(site().count('POST /api/track'), 0);
    expect(site().count('API POST /track'), 0);
    expect(site().count('API OPTIONS /track'), 0);
    final (twice, refused) = await rig.service.deny(id);
    expect(twice, 409);
    expect(refused, {'error': 'not-pending'});
  });

  test('a denied click shoots the page before it', () async {
    final rig = newRig();
    var (status, body) = await rig.service.capture(rig.draft, {
      'url': '${site().base}/index.html',
      'name': 'pay',
      'steps': [
        {'click': 'Zapłać'},
        {'click': 'Domeny'},
      ],
      'highlight': 'Domeny',
    });
    expect(status, 409, reason: '$body');
    final req = requestOf(body);
    expect(req['reason'], 'deny-list');
    (status, body) = await rig.service.deny(req['id']! as String);
    expect(status, 200, reason: '$body');
    // The refused button is outlined.
    expect(redPixels(asset(rig, body['asset'])).$3, greaterThan(3000));
    expect(site().count('POST /api/pay'), 0);
  });
}
