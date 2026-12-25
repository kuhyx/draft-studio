/// Revising a pending proposal over HTTP (Python's `tests/test_revise.py`; the
/// prompt, CLI and fake cases are in `claude_test` and `claude_fake_test`).
library;

import 'package:draft_studio_server/src/json.dart';
import 'package:test/test.dart';

import 'support/web_rig.dart';

const _text = 'alpha beta gamma end';
const _old = 'alpha 2 gamma better';

/// A server with one draft holding [_text], and its `propose` over `body`.
Future<(Web, String, Future<(int, Json)> Function(Json))> _served() async {
  final web = await Web.start();
  final (_, made) = await web.call('POST', '/api/drafts', {'kind': 'text'});
  final did = '${made['id']}';
  await web.call('PUT', '/api/drafts/$did', {
    'text': _text,
    'claude': <Object?>[],
  });
  return (
    web,
    did,
    (Json body) => web.call('POST', '/api/drafts/$did/propose', body),
  );
}

Json _ask(int to, String previous) => {
  'text': _text,
  'from': 0,
  'to': to,
  'previous': previous,
};

void main() {
  test('propose with previous', () async {
    final (web, did, propose) = await _served();
    final body = {..._ask(16, _old), 'instruction': 'shorter'};
    final (status, prop) = await propose(body);
    expect(status, 200);
    expect(prop, {
      'replacement': 'alpha 2 gamma',
      'from': 0,
      'to': 16,
      'stripped': <Object?>[],
      'dropped': <Object?>[],
      'partial': false,
      'outcome': 'ok',
      'proposal': 1,
    });
    final logged = web.logged(did, 'proposal').last;
    expect(logged['previous'], _old);
    expect(logged['instruction'], 'shorter');
    final (refused, error) = await propose({...body, 'previous': 5});
    expect(refused, 400);
    expect(error, {'error': 'bad-previous'});
  });

  test('a revision keeps the links of the old replacement', () async {
    // The fake keeps all but the last word, so the revision still links what
    // `previous` linked.
    final (_, _, propose) = await _served();
    final (status, prop) = await propose(
      _ask(5, 'alpha ![](assets/nope.png) tail'),
    );
    expect(status, 200);
    expect(prop['replacement'], 'alpha ![](assets/nope.png)');
    expect(prop['stripped'], isEmpty);
  });

  test('a revision adding an invented image is stripped', () async {
    final (web, _, propose) = await _served();
    web.claude.onRewrite = () => {
      'replacement': '$_old\n![](https://e.com/new.png)',
      'captures': <Object?>[],
    };
    final (status, prop) = await propose(_ask(5, _old));
    expect(status, 200);
    expect(prop['replacement'], _old);
    expect(prop['stripped'], ['![](https://e.com/new.png)']);
  });
}
