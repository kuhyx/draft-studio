// The ledger of reused grants; the service half is in service_reuse_test.dart.
import 'package:draft_studio_server/src/capture/reuse.dart';
import 'package:draft_studio_server/src/capture/spec.dart';
import 'package:draft_studio_server/src/capture/volatile.dart';
import 'package:test/test.dart';

const Request impersonate = ('POST', 'https://panel.example/api/i?id=1');
const Request chat = ('POST', 'https://b/2');

final Spec walk = parse({
  'url': 'https://panel.example/',
  'name': 'w',
  'steps': [
    {'click': 'ZALOGUJ JAKO'},
    {
      'shot': {'name': 'a'},
    },
  ],
});

void main() {
  var now = 1000.0;
  late Ledger ledger;

  setUp(() {
    now = 1000.0;
    ledger = Ledger(() => now);
  });

  List<List<Request>> kept({
    String draft = 'd',
    List<Denial> denials = const [],
  }) => [for (final g in ledger.grants('w', draft, walk, denials)) g.requests];

  test('a submit is never kept and a denial wins', () {
    ledger.remember(
      'w',
      'd',
      const Grant(0, click: false, requests: [impersonate, ('SUBMIT', '/x')]),
    );
    expect(ledger.grants('w', 'd', walk, []), [
      const Grant(0, click: false, requests: [impersonate]),
    ]);
    expect(
      kept(
        denials: [
          const Denial(3, click: false, requests: [impersonate]),
        ],
      ),
      isEmpty,
    );
  });

  test('a deny drops the walk grant and never allows', () {
    ledger
      ..remember(
        'w',
        'd',
        const Grant(0, click: false, requests: [impersonate, chat]),
      )
      // Another draft's deny, and a walk it does not know, change nothing.
      ..deny('w', 'other', const Denial(0, click: false, requests: [chat]))
      ..deny('none', 'd', const Denial(0, click: false, requests: [chat]));
    expect(kept(), [
      [impersonate, chat],
    ]);
    ledger.deny('w', 'd', const Denial(0, click: false, requests: [chat]));
    expect(kept(), [
      [impersonate],
    ]);
    expect(ledger.grants('w', 'd', walk, []).single.click, isFalse);
  });

  test('a grant ends after its window, for its own draft only', () {
    ledger.remember(
      'w',
      'd',
      const Grant(0, click: false, requests: [impersonate]),
    );
    expect(kept(draft: 'other'), isEmpty);
    now += reuseS - 1;
    expect(kept(), hasLength(1));
    now += 1;
    expect(kept(), isEmpty);
  });
}
