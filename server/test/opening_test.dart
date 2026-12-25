import 'package:draft_studio_server/src/apiutil.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/opening.dart';
import 'package:draft_studio_server/src/store.dart';
import 'package:test/test.dart';

import 'support/temp.dart';

Matcher refuses(String code) =>
    throwsA(isA<ApiError>().having((e) => e.code, 'code', code));

void main() {
  late Store store;
  setUp(() {
    ownEnvironment();
    store = tempStore();
  });

  const body = {'key': 'app/one', 'kind': 'text', 'text': 'Hi'};

  test('the first open makes the draft, later ones leave it alone', () {
    final first = openDraft(store, body);
    final meta = first['meta']! as Json;
    expect(meta['phase'], editing);
    expect(first['text'], 'Hi');
    expect(first['claude'], [
      [0, 2],
    ]);
    expect(first['holds'], isEmpty);
    final again = openDraft(store, {...body, 'text': 'new'});
    expect(again['text'], 'Hi');
    expect(byKey(store, 'app/one'), meta['id']);
    expect(openDraft(store, {'id': meta['id']})['text'], 'Hi');
  });

  test('an empty text has no tint', () {
    final state = openDraft(store, {'key': 'app/two', 'kind': 'text'});
    expect(state['claude'], isEmpty);
  });

  test('bad bodies are named', () {
    expect(() => openDraft(store, 1), refuses('bad-key'));
    expect(() => openDraft(store, {'key': 'no'}), refuses('bad-key'));
    expect(() => openDraft(store, {'key': 'a/b'}), refuses('bad-kind'));
    expect(
      () => openDraft(store, {...body, 'subject': 1}),
      refuses('bad-open'),
    );
  });

  test('the request span and the context', () {
    expect(span({'text': 'ab', 'from': 0, 'to': 2}), ('ab', 0, 2));
    for (final bad in <Json>[
      {},
      {'text': 'ab', 'from': true, 'to': 2},
      {'text': 'ab', 'from': 2, 'to': 1},
      {'text': 'ab', 'from': 0, 'to': 3},
    ]) {
      expect(() => span(bad), refuses('bad-span'));
    }
    final error = ApiError(411, 'x', close: true);
    expect(('$error', error.headers), ('x', closing));
    final state = openDraft(store, body);
    (state['meta']! as Json)['intake'] = [
      {'q': 'a', 'a': null},
      {'q': 'b', 'a': 'c'},
    ];
    final made = context(state, instruction: 'do');
    expect(made.text, 'Hi');
    expect(made.intake, hasLength(1));
    expect(made.instruction, 'do');
  });
}
