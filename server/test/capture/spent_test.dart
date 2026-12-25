// One grant, one write: the journal hook and what a replay may still send.
import 'package:draft_studio_server/src/capture/spec.dart';
import 'package:draft_studio_server/src/capture/spent.dart';
import 'package:draft_studio_server/src/capture/volatile.dart';
import 'package:test/test.dart';

const Request one = ('POST', 'http://x/one');
const Request two = ('PUT', 'http://x/two');

void main() {
  test('outside a run there is nothing to note', () => note(one));

  test('the hook holds for its block only, nested ones too', () async {
    final outer = <Request>[];
    final inner = <Request>[];
    await journaling(outer.add, () async {
      await journaling(inner.add, () async => note(two));
      note(one);
    });
    note(two);
    expect(outer, [one]);
    expect(inner, [two]);
  });

  test('a grant loses the pairs already sent', () {
    const grant = Grant(1, click: true, requests: [one, two]);
    final left = without(grant, [one]);
    expect(left.step, 1);
    expect(left.click, isTrue);
    expect(left.requests, [two]);
    expect(identical(without(grant, const []), grant), isTrue);
  });

  test('a denial stays a denial', () {
    const denial = Denial(2, click: false, requests: [one]);
    final left = without(denial, [one]);
    expect(left, isA<Denial>());
    expect(left.requests, isEmpty);
  });

  test('a pair sent with other per-run tokens is used up too', () {
    const grant = Grant(
      0,
      click: false,
      requests: [('POST', 'http://x/a?_reqid=1')],
    );
    expect(without(grant, [('POST', 'http://x/a?_reqid=2')]).requests, isEmpty);
  });
}
