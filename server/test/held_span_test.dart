/// A held answer's span follows the draft text (Python's
/// `tests/test_held_span.py`).
library;

import 'package:draft_studio_server/src/json.dart';
import 'package:test/test.dart';

import 'support/held_rig.dart';
import 'support/web_rig.dart';

const _head = 'Head line.\n\n';
const _tail = '\n\nTail line.';
const _all = '$_head$save$_tail';

/// A hold on [save] with text before and after it.
Future<(Web, String, Json)> _holdInContext() async {
  final web = await Web.start();
  final did = web.textDraft(_all);
  final (status, body) = await web.propose(did, save);
  expect(status, 202, reason: '$body');
  return (web, did, body['held']! as Json);
}

Future<(Object?, Object?)> _spanOf(Web web, String did) async {
  final held = (await web.heldOf(did)).single;
  return (held['from'], held['to']);
}

/// The span of [save] behind [before].
(int, int) _after(String before) =>
    (before.length, before.length + save.length);

void _edit(Web web, String did, String text) =>
    web.app.store.save(did, {'text': text});

void main() {
  test('the view starts at the ask positions', () async {
    final (web, did, held) = await _holdInContext();
    expect((held['from'], held['to']), _after(_head));
    expect(await _spanOf(web, did), _after(_head));
  });

  test('an insert before the span moves it', () async {
    final (web, did, _) = await _holdInContext();
    _edit(web, did, 'Intro 😀 line.\n\n$_all');
    expect(await _spanOf(web, did), _after('Intro 😀 line.\n\n$_head'));
  });

  test('an insert after the span leaves it', () async {
    final (web, did, _) = await _holdInContext();
    _edit(web, did, '$_all More.');
    expect(await _spanOf(web, did), _after(_head));
  });

  test('several edits before the span add up', () async {
    final (web, did, _) = await _holdInContext();
    _edit(web, did, 'A.\n\n$_all');
    _edit(web, did, 'A.\n\nBBB.\n\n$_all');
    _edit(web, did, 'A.\n\nBB.\n\n$_all');
    expect(await _spanOf(web, did), _after('A.\n\nBB.\n\n$_head'));
  });

  test('an edit inside the span has no span left to draw', () async {
    final (web, did, _) = await _holdInContext();
    final changed = save.replaceAll('kliknąć', 'nacisnąć');
    _edit(web, did, '$_head$changed$_tail');
    expect(await _spanOf(web, did), (null, null));
  });

  test('the span agrees with where the answer lands', () async {
    final (web, did, held) = await _holdInContext();
    _edit(web, did, 'Intro.\n\n$_all');
    final listed = await _spanOf(web, did);
    expect((await web.grant(ridOf(held))).$1, 200);
    final proposal = web.proposals(did).single;
    expect(listed, (proposal['from'], proposal['to']));
  });
}
