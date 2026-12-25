import 'package:draft_studio_server/src/apiutil.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/proposalapi.dart';
import 'package:draft_studio_server/src/store.dart';
import 'package:test/test.dart';

import 'support/temp.dart';

Matcher refuses(int status, String code) => throwsA(
  isA<ApiError>()
      .having((e) => e.status, 'status', status)
      .having((e) => '$e', 'code', code),
);

void main() {
  late Store store;
  late String id;
  const ask = {'text': 'one two three', 'from': 4, 'to': 7};

  setUp(() {
    ownEnvironment();
    store = tempStore();
    id = store.create('text')['id']! as String;
    store.save(id, {'text': 'one two three', 'phase': editing});
  });

  List<Object?> pending() => store.get(id)['proposals']! as List;

  test('the route takes a numbered proposal', () {
    final match = route.firstMatch('/api/drafts/ab/proposals/3/accept')!;
    expect([match[1], match[2], match[3]], ['ab', '3', 'accept']);
    expect(route.hasMatch('/api/drafts/a/proposals/x/accept'), isFalse);
  });

  test('landing keeps a proposal and notes the job', () {
    final landed = land(store, id, ask, '2', job: 'j1', missing: ['k']);
    expect(landed['outcome'], 'ok');
    expect(landed['proposal'], isNotNull);
    expect(pending(), hasLength(1));
    expect(store.landed(id, 'j1'), isTrue);
  });

  test('an edit of the span since the ask is stale', () {
    store.save(id, {'text': 'one TWO three'});
    expect(land(store, id, ask, '2'), {'outcome': 'stale', 'proposal': null});
    expect(pending(), isEmpty);
    land(store, id, ask, '2', job: 'j2');
    expect(store.landed(id, 'j2'), isTrue);
  });

  test('accept applies the change', () {
    final pid = land(store, id, ask, '2')['proposal']! as int;
    final state = resolve(store, id, pid, 'accept', <String, Object?>{});
    expect(state['text'], 'one 2 three');
    expect(state['claude'], [
      [4, 5],
    ]);
    expect(pending(), isEmpty);
  });

  test('accepting what is there changes nothing', () {
    final pid = land(store, id, ask, '2')['proposal']! as int;
    final state = accept(store, id, pid, {'text': 'two'});
    expect(state['text'], 'one two three');
    expect(pending(), hasLength(1));
  });

  test('reject drops it, or only some hunks', () {
    final pid = land(store, id, ask, '2 and 2')['proposal']! as int;
    reject(store, id, pid, {'replacement': '2'});
    expect((pending().single! as Json)['replacement'], '2');
    final rev = (pending().single! as Json)['rev'];
    resolve(store, id, pid, 'reject', {'rev': rev});
    expect(pending(), isEmpty);
  });

  test('bad calls are named', () {
    final pid = land(store, id, ask, '2')['proposal']! as int;
    expect(
      () => resolve(store, id, pid, 'accept', 'x'),
      refuses(400, 'bad-json'),
    );
    expect(
      () => accept(store, id, pid, {'text': 1}),
      refuses(400, 'bad-resolve'),
    );
    expect(() => reject(store, id, 99, {}), refuses(404, 'no-proposal'));
    expect(
      () => accept(store, id, pid, {'rev': 99}),
      throwsA(
        isA<ApiError>()
            .having((e) => e.status, 'status', 409)
            .having((e) => e.body['state'], 'state', isNotNull),
      ),
    );
  });
}
