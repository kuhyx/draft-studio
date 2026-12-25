/// A proposal whose screenshots were all dropped is held failed: retried,
/// dismissed, or landing partial (Python's `tests/test_shots_failed.py`; its
/// other cases are in `shots_test`).
library;

import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/shotreq.dart';
import 'package:test/test.dart';

import 'support/held_rig.dart';
import 'support/web_rig.dart';

const _step = 'Otworzyć $url i kliknąć „Pokaż szczegóły”.';
const _guide = '$_step\n\n![Twoje usługi](assets/krok3-old.png)';

/// A standalone capture: click [text] on the page, frame it.
Json _shot(String key, String text, [String walk = '']) {
  final aim = <String, Object?>{
    'text': text,
    'role': '',
    'within': '',
    'nth': 0,
  };
  return {
    'key': key,
    'walk': walk,
    'fresh': false,
    'url': url,
    'steps': [
      <String, Object?>{'kind': 'click', ...aim},
    ],
    'highlight': aim,
    'alt': key.toUpperCase(),
  };
}

/// Claude's answer: the step text, then each capture's marker line.
Json Function() _reply(List<Json> captures) =>
    () => {
      'replacement': [
        'Krok.',
        for (final c in captures) marker('${c['key']}'),
      ].join('\n\n'),
      'captures': captures,
    };

Future<Web> _web(List<String> texts, List<Json> captures) async {
  final web = await Web.start(make: () => ShotPage(texts, effects: effects));
  web.claude.onRewrite = _reply(captures);
  return web;
}

const _noTarget = {'key': 'a', 'reason': 'no-target'};

void main() {
  test(
    'all dropped is held failed with its reasons and nothing lands',
    () async {
      final web = await _web(
        ['Zapisz'],
        [_shot('a', 'Nic'), _shot('b', 'Nigdzie')],
      );
      final did = web.textDraft(_guide);
      final reply = await web.propose(did, _guide);
      expect(web.failedHold(did, reply), [
        _noTarget,
        {'key': 'b', 'reason': 'no-target'},
      ]);
    },
  );

  test('retry runs a failed hold again and releases when it works', () async {
    final web = await _web(['Zapisz'], [_shot('a', 'Nic')]);
    final did = web.textDraft(_guide);
    final reply = await web.propose(did, _guide);
    final view = reply.$2['held']! as Json;
    expect(web.failedHold(did, reply), isNotEmpty);
    expect(view['tries'], 0);

    var listing = await web.retry(did, view['id']);
    expect(listing['released'], isEmpty);
    final again = (listing['held']! as List).single as Json;
    expect(again['tries'], 1);
    expect(again['failed'], [_noTarget]);

    web.launcher.make = () => ShotPage(['Nic']);
    listing = await web.retry(did, view['id']);
    expect(listing['held'], isEmpty);
    final out = (listing['released']! as List).single as Json;
    expect(out['replacement'], contains('![A](assets/a-'));
    expect(out['dropped'], isEmpty);
    expect(out['partial'], isFalse);
  });

  test('retry of a failed walk runs it once for all its shots', () async {
    final web = await _web([], [
      _shot('a', 'Nic', 'w'),
      _shot('b', 'Nic', 'w'),
    ]);
    final did = web.textDraft(_guide);
    final reply = await web.propose(did, _guide);
    web.failedHold(did, reply);
    final runs = web.launcher.runs;
    await web.retry(did, (reply.$2['held']! as Json)['id']);
    // One walk run and its two fixes, not one run per shot.
    expect(web.launcher.runs, runs + 3);
  });

  test('dismissing a failed hold forgets it and only it', () async {
    final web = await Web.start();
    final (did, waiting) = await web.hold(); // still waiting on a permission
    web.claude.onRewrite = _reply([_shot('a', 'Nic')]);
    final (status, body) = await web.propose(did, save);
    expect(status, 202);
    final failed = body['held']! as Json;
    expect(failed['failed'], isNotEmpty);
    final (collected, count) = await web.call('POST', '/api/drafts/$did/held', {
      'collect': [failed['id'], waiting['id']],
    });
    expect(collected, 200);
    expect(count, {'collected': 1});
    final left = (await web.heldOf(did)).single;
    expect(left['id'], waiting['id']);
    expect(left['failed'], isEmpty);
  });

  test('a denied hold with a failed sibling shot lands partial', () async {
    final web = await Web.start();
    web.claude.onRewrite = _reply([_shot('a', 'Zapisz'), _shot('b', 'Nic')]);
    final did = web.textDraft(save);
    final (status, body) = await web.propose(did, save);
    expect(status, 202);
    final view = body['held']! as Json;
    expect(view['failed'], isEmpty); // one shot is still on kuhy
    expect((await web.grant(ridOf(view))).$1, 200);
    final out = (await web.releasedOf(did)).single;
    expect(out['partial'], isTrue);
    expect(out['dropped'], [
      {'key': 'b', 'reason': 'no-target'},
    ]);
    expect(web.proposals(did).single['missing'], ['b']);
  });

  test('a walk shot taken but not in the text does not save it', () async {
    final rig = Rig(launcher: FakeLauncher(() => ShotPage([])));
    rig.claude.onRewrite = () => {
      'replacement': 'Krok.\n\n${marker('b')}', // only b is placed
      'captures': [_shot('a', 'Nic', 'w'), _shot('b', 'Nic', 'w')],
    };
    // The walk ended before b's shot.
    rig.service.onCapture = () => (
      200,
      {
        'shots': [
          {'name': 'a', 'asset': 'a-1.png'},
        ],
      },
    );
    final did = rig.textDraft(_guide);
    final view = (await rig.propose(did))['held']! as Json;
    expect(rig.store.get(did)['proposals'], isEmpty);
    expect(view['requests'], isEmpty);
    expect(view['failed'], [
      {'key': 'b', 'reason': 'not-shot'},
    ]);
    final listing = await rig.api.held(did, {'retry': view['id']});
    expect(listing['released'], isEmpty);
    expect(((listing['held']! as List).single as Json)['tries'], 1);
  });
}
