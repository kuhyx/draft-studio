/// A partial grant on real chromium: a click fires two POSTs, kuhy allows one,
/// the other is never sent.
@Tags(['live'])
library;

import 'package:draft_studio_server/src/json.dart';
import 'package:test/test.dart';

import 'pngread.dart';
import 'support.dart';
import 'walk_support.dart';

void main() {
  final site = useSite();

  // The card of a click that fires two POSTs: same-origin /api/track and
  // cross-origin <api>/track.
  Future<Json> card(Rig rig) async {
    final spec = {
      'url': '${site().base}/tracker.html?api=${site().api}',
      'name': 'tracker',
      'steps': [
        {'click': 'Domeny'},
        {'wait': 'Lista domen'},
      ],
      'highlight': 'Lista domen',
    };
    var (status, body) = await capture(rig, spec);
    // A starved renderer can run the click handler after the capture went
    // quiet.
    for (var i = 0; i < 2 && status != 409; i++) {
      (status, body) = await capture(rig, spec);
    }
    expect((status, body['error']), (409, 'needs-permission'), reason: '$body');
    return requestOf(body);
  }

  List<String> pairs(Json request) => [
    for (final b in request['blocked']! as List) (b as List).join(' '),
  ];

  // The site is shared by this file's tests.
  int Function(String) since() {
    final before = Map.of(site().writes);
    return (key) => site().count(key) - (before[key] ?? 0);
  }

  test('a partial grant sends only the picked POST', () async {
    final rig = newRig();
    final sent = since();
    final found = await card(rig);
    final same = ['POST', '${site().base}/api/track'];
    expect(pairs(found), contains(same.join(' ')));
    final id = found['id']! as String;
    final (status, body) = await rig.service.grant(
      id,
      body: {
        'allow': [same],
      },
    );
    // The cross-origin POST stays blocked and does not card again.
    expect(status, 200, reason: '$body');
    final png = asset(rig, body['asset']);
    expect(redPixels(png).$3, greaterThan(3000)); // the shot is taken
    expect(sent('POST /api/track'), 1);
    expect(sent('API POST /track'), 0);
    expect(sent('API OPTIONS /track'), 0);
    final (twice, refused) = await rig.service.grant(id);
    expect(twice, 409);
    expect(refused, {'error': 'not-pending'});
    final (missing, gone) = await rig.service.grant(
      '0' * 16,
      body: {
        'allow': [same],
      },
    );
    expect(missing, 404);
    expect(gone, {'error': 'not-found'});
  });

  test('a pair that was not blocked is refused, nothing is sent', () async {
    final rig = newRig();
    final sent = since();
    final found = await card(rig);
    final (status, body) = await rig.service.grant(
      found['id']! as String,
      body: {
        'allow': [
          ['POST', '${site().base}/api/other'],
        ],
      },
    );
    expect(status, 400);
    expect(body, {'error': 'not-blocked'});
    for (final key in site().writes.keys.where((k) => !k.contains('GET'))) {
      expect(sent(key), 0, reason: key); // no write reached the site
    }
    final pending = rig.service.listPending().$2['requests']! as List;
    expect([for (final r in pending) (r as Json)['id']], [found['id']]);
  });

  test('the picked preflight goes out, the other POST stays denied', () async {
    final rig = newRig();
    final sent = since();
    final found = await card(rig);
    final preflight = ['OPTIONS', '${site().api}/track'];
    var (status, body) = await rig.service.grant(
      found['id']! as String,
      body: {
        'allow': [preflight],
      },
    );
    expect(status, 409, reason: '$body');
    // The same-origin POST is not asked again.
    expect(pairs(requestOf(body)), ['POST ${site().api}/track']);
    (status, body) = await rig.service.grant(requestId(body));
    expect(status, 200, reason: '$body');
    // The preflight the first run was given (and the re-run's).
    expect(sent('API OPTIONS /track'), greaterThanOrEqualTo(1));
    expect(sent('API POST /track'), 1);
    expect(sent('POST /api/track'), 0);
  });
}
