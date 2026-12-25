/// Dedicated workers on real headless chromium: the capture runs, and their
/// writes are still refused. Chromium attaches a dedicated worker as its own
/// target with no Fetch domain; enabling it there failed every capture of a
/// page that starts one (Google Maps, 2026-11-27).
@Tags(['live'])
library;

import 'package:draft_studio_server/src/json.dart';
import 'package:test/test.dart';

import 'pngread.dart';
import 'support.dart';

const save = 'POST /api/worker-save';

void main() {
  final site = useSite();

  test('a page with workers is captured, their writes refused', () async {
    final rig = newRig();
    final (status, body) = await rig.service.capture(rig.draft, {
      'url': '${site().base}/worker.html',
      'name': 'workers',
      'steps': [
        {'wait': 'Wątki zablokowane'},
        {'click': 'Uruchom wątek'},
        {'wait': 'Wątek odczytał'},
      ],
      'highlight': 'Uruchom wątek',
    });
    expect(status, 200, reason: '$body');
    expect(site().count('POST /api/worker'), 0);
    expect(site().count('POST /api/nested'), 0);
  });

  // A click starts a worker that POSTs: the permission request it ends in.
  Future<Json> startWorkerWrite(Rig rig) async {
    final spec = {
      'url': '${site().base}/worker.html?save',
      'name': 'worker-save',
      'steps': [
        {'click': 'Uruchom wątek'},
      ],
      'highlight': 'Uruchom wątek',
    };
    var (status, body) = await rig.service.capture(rig.draft, spec);
    // A starved renderer can run the click handler after the capture went
    // quiet.
    for (var i = 0; i < 2 && status != 409; i++) {
      (status, body) = await rig.service.capture(rig.draft, spec);
    }
    expect((status, body['error']), (409, 'needs-permission'), reason: '$body');
    return requestOf(body);
  }

  test("a worker's write asks, then is sent once when granted", () async {
    final rig = newRig();
    final before = site().count(save); // the site outlives the test
    final req = await startWorkerWrite(rig);
    expect(
      (req['reason'], req['detail']),
      ('request', 'POST ${site().base}/api/worker-save'),
    );
    expect(site().count(save), before);
    final id = req['id']! as String;
    final (status, body) = await rig.service.grant(id);
    expect(status, 200, reason: '$body');
    expect(site().count(save), before + 1);
    final (twice, refused) = await rig.service.grant(id);
    expect(twice, 409);
    expect(refused, {'error': 'not-pending'});
  });

  test("a worker's denied write is never sent, the shot is taken", () async {
    final rig = newRig();
    final before = site().count(save);
    final req = await startWorkerWrite(rig);
    final (status, body) = await rig.service.deny(req['id']! as String);
    expect(status, 200, reason: '$body');
    // The highlight is drawn.
    expect(redPixels(asset(rig, body['asset'])).$3, greaterThan(3000));
    expect(site().count(save), before);
  });
}
