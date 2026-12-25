/// Capture against real headless chromium: deny list, CORS, popups and
/// frames, writes at shutdown.
@Tags(['live'])
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'pngread.dart';
import 'support.dart';

void main() {
  final site = useSite();

  test('the deny list and a form submit never click', () async {
    final rig = newRig();
    final base = {
      'url': '${site().base}/index.html',
      'name': 'pay',
      'highlight': null,
    };
    var (status, body) = await rig.service.capture(rig.draft, {
      ...base,
      'steps': [
        {'click': 'Zapłać'},
      ],
    });
    expect(status, 409, reason: '$body');
    final req = requestOf(body);
    expect((req['reason'], req['detail']), ('deny-list', 'zaplac'));
    final shot = rig.service.pending.shot(req['id']! as String);
    Directory(keepDir).createSync(recursive: true);
    File(p.join(keepDir, 'refused-zaplac.png')).writeAsBytesSync(shot);
    (status, body) = await rig.service.capture(rig.draft, {
      ...base,
      'steps': [
        {'click': 'Wyślij'},
      ],
    });
    expect(status, 409, reason: '$body');
    expect(requestOf(body)['reason'], 'submit');
    (status, body) = await rig.service.capture(rig.draft, {
      ...base,
      'steps': [
        {'click': 'Pokaż szczegóły'},
        {'wait': 'Szczegóły widoczne'},
      ],
    });
    expect(status, 200, reason: '$body');
    expect(site().count('POST /api/pay'), 0);
    expect(site().count('POST /form'), 0);
  });

  test('a CORS preflight for a read goes through', () async {
    final rig = newRig();
    final (status, body) = await rig.service.capture(rig.draft, {
      'url': '${site().base}/cors.html?api=${site().api}',
      'name': 'cors',
      'steps': [
        {'wait': 'Liczba 7'},
      ],
    });
    expect(status, 200, reason: '$body');
    expect(site().count('API OPTIONS /data'), greaterThanOrEqualTo(1));
    expect(site().count('API GET /data'), greaterThanOrEqualTo(1));
    expect(site().count('API POST /save'), 0);
  });

  test('a CORS preflight for a write stays refused', () async {
    final rig = newRig();
    final (status, body) = await rig.service.capture(rig.draft, {
      'url': '${site().base}/cors.html?api=${site().api}',
      'name': 'cors-save',
      'steps': [
        {'click': 'Przekaz dane'},
      ],
      'highlight': 'Przekaz dane',
    });
    expect((status, body['error']), (409, 'needs-permission'), reason: '$body');
    final req = requestOf(body);
    expect(
      (req['reason'], req['detail']),
      ('request', 'OPTIONS ${site().api}/save'),
    );
    expect(site().count('API OPTIONS /save'), 0);
    expect(site().count('API POST /save'), 0);
  });

  test('popups and cross-site frames cannot post', () async {
    final rig = newRig();
    final (status, body) = await rig.service.capture(rig.draft, {
      'url': '${site().base}/escape.html',
      'name': 'escape',
      'steps': [
        {'click': 'Otwórz okno'},
      ],
    });
    (int, int) sent() =>
        (site().count('POST /api/frame'), site().count('POST /api/popup'));
    expect(sent(), (0, 0), reason: '$status $body');
    // The popup takes the foreground; our tab must still answer (highlight,
    // screenshot), not hang to 504.
    expect((status, body['error']), (409, 'needs-permission'), reason: '$body');
    final req = requestOf(body);
    expect(
      (req['reason'], req['detail']),
      ('request', 'POST ${site().base}/api/popup'),
    );
    final id = req['id']! as String;
    expect(redPixels(rig.service.pending.shot(id)).$3, greaterThan(3000));
    final (granted, reply) = await rig.service.grant(id);
    expect(granted, 200, reason: '$reply');
    expect(sent(), (0, 1));
    // The goodbye beacons of the closed popup and frame.
    expect(site().count('POST /api/bye'), 0);
  });

  test('writes still on their way at shutdown are refused', () async {
    final rig = newRig();
    final (status, body) = await rig.service.capture(rig.draft, {
      'url': '${site().base}/leak.html',
      'name': 'leak',
      'highlight': 'Zapisz',
    });
    expect(status, 200, reason: '$body');
    expect(site().count('POST /api/leak'), 0);
    expect(site().count('POST /api/leak-beacon'), 0);
  });
}
