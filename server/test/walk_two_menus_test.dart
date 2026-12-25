/// A fixed aim and the click stay together (Python's `TwoMenus` tests of
/// `tests/test_walk_align.py`).
library;

import 'package:draft_studio_server/src/capture/aim.dart';
import 'package:draft_studio_server/src/capture/policy.dart';
import 'package:draft_studio_server/src/capture/volatile.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:test/test.dart';

import 'support/walk_page.dart';
import 'support/web_rig.dart';

/// Two „Domeny” (refs 0, 1); only ref [opens] leads to the domain list. Logs
/// each frame and click.
class _TwoMenus extends Owner {
  new(this.opens, this.log);

  final int opens;
  final List<(String, int)> log;

  @override
  bool opensList(Target target) => target.ref == opens;

  @override
  Future<List<Target>> find(Aim aim) async {
    final within = aim.within ?? '';
    if (aim.text != 'Domeny' || within.isNotEmpty) return await super.find(aim);
    var refs = [
      for (final (i, t) in texts.indexed)
        if (t == 'Domeny') i,
    ];
    if (aim.nth case final nth? when nth != 0) {
      final index = nth > 0 ? nth - 1 : refs.length + nth;
      refs = index >= 0 && index < refs.length ? [refs[index]] : [];
    }
    return [
      for (final i in refs) Target(ref: i, tag: 'button', text: 'Domeny'),
    ];
  }

  @override
  Future<List<Request>> click(
    Target target, {
    required bool allowSubmit,
    required List<Request> allowed,
  }) {
    if (target.text == 'Domeny') log.add(('click', target.ref));
    return super.click(target, allowSubmit: allowSubmit, allowed: allowed);
  }

  @override
  Future<bool> highlight(Target target) {
    if (target.text == 'Domeny') log.add(('frame', target.ref));
    return super.highlight(target);
  }
}

/// Runs [captures], granting the one card, with [fix] answering the misses.
Future<(List<(Object?, Object?)>, List<(String, int)>, Web, String)> _run(
  List<Json> captures,
  int opens,
  Json Function(Json capture, Json error) fix,
) async {
  final asked = <(Object?, Object?)>[];
  final log = <(String, int)>[];
  final (web, did, reply) = await startWalk(
    captures,
    () => _TwoMenus(opens, log),
  );
  web.claude.onError = (capture, error) {
    asked.add((capture['key'], error['step']));
    return fix(capture, error);
  };
  log.clear();
  // The granted run misses its target (422); the held answer then has it fixed.
  await web.grant(cardOf(reply));
  return (asked, log, web, did);
}

Future<void> _allLanded(Web web, String did) async {
  final out = (await web.releasedOf(did)).single;
  expect(out['dropped'], isEmpty);
  expect(imagesOf(web, did, out['replacement']), keys);
}

void main() {
  test('a fixed highlight moves the click with it', () async {
    // The live run: highlight fixed to nth 1, click left ambiguous, then fixed
    // to nth 2 on its own.
    final captures = walk();
    captures[1]['highlight'] = aim('Domeny');
    captures[2]['steps'] = [click('Domeny')];
    final (asked, log, web, did) = await _run(
      captures,
      0,
      (capture, error) => error['step'] == null
          ? {...capture, 'highlight': aim('Domeny', '', '', 1)}
          : {
              ...capture,
              'steps': [click('Domeny', nth: 2)],
            },
    );
    expect(asked, [('dashboard', null)]);
    expect(log.sublist(log.length - 2), [('frame', 0), ('click', 0)]);
    await _allLanded(web, did);
  });

  test(
    'a fix that retargets the click is kept and the frame follows',
    () async {
      final captures = walk();
      captures[1]['highlight'] = aim('Domeny', '', '', 1);
      captures[2]['steps'] = [click('Domeny', nth: 1)];
      final (asked, log, web, did) = await _run(
        captures,
        1,
        (capture, error) => {
          ...capture,
          'steps': [click('Domeny', nth: 2)],
        },
      );
      expect(asked, [('domains', null)]);
      expect(log.sublist(log.length - 2), [('frame', 1), ('click', 1)]);
      await _allLanded(web, did);
    },
  );
}
