/// A chat widget's preflight on real chromium: its card says which write it
/// announces, and a deny sticks.
@Tags(['live'])
library;

import 'package:draft_studio_server/src/json.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  final site = useSite();

  Json spec() => {
    'url': '${site().base}/tracker.html?api=${site().api}',
    'name': 'tracker',
    'steps': [
      {'click': 'Domeny'},
      {'wait': 'Lista domen'},
    ],
    'highlight': 'Lista domen',
  };

  // The card of tracker.html's click: a same-origin POST and a cross-origin
  // JSON POST (preflighted).
  Future<Json> card(Rig rig) async {
    var (status, body) = await rig.service.capture(rig.draft, spec());
    // A starved renderer can run the click handler after the capture went
    // quiet.
    for (var i = 0; i < 2 && status != 409; i++) {
      (status, body) = await rig.service.capture(rig.draft, spec());
    }
    expect((status, body['error']), (409, 'needs-permission'), reason: '$body');
    return requestOf(body);
  }

  test('the preflight entry announces the POST', () async {
    final found = await card(newRig());
    final pairs = [
      for (final b in found['blocked']! as List) (b as List).join(' '),
    ];
    final pre = 'OPTIONS ${site().api}/track';
    final same = 'POST ${site().base}/api/track';
    expect(pairs, containsAll([pre, same]));
    final announces = found['announces']! as List;
    expect(announces, hasLength(pairs.length));
    expect(announces[pairs.indexOf(pre)], 'POST');
    expect(announces[pairs.indexOf(same)], isNull);
  });

  test('a denied card does not come back and nothing is sent', () async {
    final rig = newRig();
    final found = await card(rig);
    var (status, body) = await rig.service.deny(found['id']! as String);
    expect(status, 200, reason: '$body');
    const keys = ['POST /api/track', 'API OPTIONS /track', 'API POST /track'];
    // The site is shared by this file's tests.
    final before = [for (final k in keys) site().count(k)];
    // Follows nothing: a new walk.
    (status, body) = await rig.service.capture(rig.draft, spec());
    expect(status, 200, reason: '$body');
    expect(body, contains('asset'));
    expect(rig.service.listPending().$2['requests'], isEmpty);
    expect([for (final k in keys) site().count(k)], before);
  });
}
