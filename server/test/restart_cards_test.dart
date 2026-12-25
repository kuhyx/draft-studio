/// A permission card and its held answer live on disk: a new server answers
/// them where the old one left off (Python's `tests/test_restart_cards.py`).
library;

import 'package:draft_studio_server/src/json.dart';
import 'package:test/test.dart';

import 'support/held_rig.dart';
import 'support/web_rig.dart';

void main() {
  test('a card waiting for kuhy is answerable after a restart', () async {
    final old = await Web.start();
    final (did, held) = await old.hold();
    final web = await old.restart();
    final rid = ridOf(held);
    expect([for (final r in await web.pending()) (r! as Json)['id']], [rid]);
    expect([for (final h in await web.heldOf(did)) h['id']], [held['id']]);
    // The new server reruns the capture.
    expect((await web.grant(rid)).$1, 200);
    final out = (await web.releasedOf(did)).single;
    expect(out['id'], held['id']);
    expect(out['replacement'], contains('](assets/'));
    expect(out['replacement'], contains(save));
  });

  test('a denied card is answerable after a restart too', () async {
    final old = await Web.start();
    final (did, held) = await old.hold();
    final web = await old.restart();
    final rid = ridOf(held);
    final (status, _) = await web.call(
      'POST',
      '/api/captures/$rid/deny',
      <String, Object?>{},
    );
    expect(status, 200);
    expect(await web.releasedOf(did), hasLength(1));
  });
}
