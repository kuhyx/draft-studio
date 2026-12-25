/// A `type` step in real chromium: asked once, typed as real input (the page's
/// own listener reacts), the old value replaced, the form never submitted. A
/// password field is never typed into either: a page that shows one is a login
/// page, refused before any step.
@Tags(['live'])
library;

import 'package:test/test.dart';

import 'support.dart';
import 'walk_support.dart';

const _search = 'Wpisz nazwę firmy';
const _found = 'ul. Czaszkowska 12, Kalisz';

void main() {
  final site = useSite();

  test('typing is asked once, then the page reacts, no submit', () async {
    final rig = newRig();
    var (status, body) = await capture(rig, {
      'url': '${site().base}/type/search.html',
      'name': 'claim',
      'steps': [
        {
          'type': {'into': _search, 'text': 'Gabinet Kalisz'},
        },
        {'wait': _found},
        {
          'shot': {'name': 'results', 'highlight': _found},
        },
      ],
    });
    expect(status, 409, reason: '$body');
    expect(requestOf(body)['reason'], 'input');
    expect(requestOf(body)['stepText'], '$_search ← „Gabinet Kalisz”');
    (status, body) = await rig.service.grant(requestId(body));
    expect(status, 200, reason: '$body');
    expect(shotNames(body), ['results']);
    final png = asset(rig, shotsOf(body).first['asset']);
    expect(png.sublist(0, 4), [0x89, 0x50, 0x4e, 0x47]);
    expect(site().count('POST /type/claim'), 0);
    expect(writesSent(site()), 0);
  });
}
