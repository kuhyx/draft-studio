/// A walk that fails at step N keeps the shots it took before it (Python's
/// `tests/test_shots_keep.py`; its other cases are in `capture/routes_test`
/// and `capture/walk_runner_test`).
library;

import 'package:draft_studio_server/src/capture/errors.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:test/test.dart';

import 'support/held_rig.dart';
import 'support/walk_page.dart';
import 'support/web_rig.dart';

/// Taken before the walk's 2nd click.
const _kept = ['login', 'dashboard'];

/// kuhy's walk whose 2nd click misses (a typo in its text). Not a typo in its
/// scope: a click on the text just framed takes the frame's aim.
List<Json> _brokenWalk() {
  final captures = walk();
  captures[2]['steps'] = [click('Domenny', within: 'Twoje usługi')];
  return captures;
}

/// Claude's fix is unusable: the walk stays failed at that click.
Json _noFix(Json capture, Json error) => {'bad': 1};

List<Object?> _keys(Object? dropped) => [
  for (final d in dropped! as List) (d as Json)['key'],
];

void main() {
  test('shots before the failed click land, the rest is missing', () async {
    final (web, did, reply) = await startWalk(_brokenWalk());
    web.claude.onError = _noFix;
    await web.grant(cardOf(reply));
    final out = await web.landed(did);
    expect(out['partial'], isTrue);
    expect(imagesOf(web, did, out['replacement']), _kept);
    expect(out['dropped'], [
      {'key': 'domains', 'reason': 'no-target'},
      {'key': 'menu', 'reason': 'no-target'},
    ]);
    expect(web.proposals(did).single['missing'], ['domains', 'menu']);
  });

  test('a fix run failing earlier keeps the shots already taken', () async {
    // The fix run dies before any shot (chromium broke).
    final fixes = <Object?>[];
    final (web, did, reply) = await startWalk(_brokenWalk());
    web.claude.onError = (capture, error) {
      fixes.add(capture['key']);
      web.launcher.make = () => ChromiumFailed('broke');
      return {
        ...capture,
        'steps': [click('Domeny', within: 'Twoje usługi')],
      };
    };
    await web.grant(cardOf(reply));
    final out = await web.landed(did);
    expect(fixes, ['domains']);
    expect(imagesOf(web, did, out['replacement']), _kept);
    expect(_keys(out['dropped']), ['domains', 'menu']);
  });

  test('a walk failing before any shot still holds as failed', () async {
    // None taken: never released as text only.
    final captures = walk();
    captures[0] = {...captures[0], 'highlight': aim('Brak')};
    final web = await Web.start(make: Owner.new);
    web.claude
      ..onRewrite = replyOf(captures)
      ..onError = _noFix;
    final did = web.textDraft(guide);
    final reply = await web.propose(did, guide, askWalk);
    expect(_keys(web.failedHold(did, reply)).toSet(), keys.toSet());
    expect(assetsOf(web.app.store, did), isEmpty);
  });
}
