/// Per-run URL tokens: a grant still matches when f.sid and _reqid change.
library;

import 'package:draft_studio_server/src/capture/guard.dart';
import 'package:draft_studio_server/src/capture/spec.dart';
import 'package:draft_studio_server/src/capture/spent.dart' as spent;
import 'package:draft_studio_server/src/capture/volatile.dart';
import 'package:test/test.dart' hide same;

import '../support/capture_fakes.dart';

const bx =
    'https://business.google.com/_/GeoMerchantFrontendSignupUi/data/'
    'batchexecute';
const run1 =
    '$bx?rpcids=cDRQgf&source-path=%2Fcreate&f.sid=-5481698518004436257'
    '&hl=pl&_reqid=143387&rt=c';
const run2 =
    '$bx?rpcids=cDRQgf&source-path=%2Fcreate&f.sid=4111324470262907483'
    '&hl=pl&_reqid=143407&rt=c';

void main() {
  test('only the named tokens are masked', () {
    const a = ('POST', run1);
    expect(same(a, ('POST', run2)), isTrue);
    expect(shape(a), shape(('POST', run2)));
    expect(shape(a), isNot(a));
    for (final other in [
      ('POST', run2.replaceAll('cDRQgf', 'xYz')),
      ('POST', run2.replaceAll('rt=c', 'rt=j')),
      ('PUT', run2),
      ('POST', run2.replaceAll('&hl=pl', '')),
      ('POST', run2.replaceAll('business.google.com', 'evil.example')),
    ]) {
      expect(same(a, other), isFalse, reason: '$other');
    }
    const plain = ('POST', 'https://x.example/api?id=5');
    expect(shape(plain), plain);
    expect(same(plain, ('POST', 'https://x.example/api?id=6')), isFalse);
  });

  test('a shape is spelled as Python spells it', () {
    expect(
      shape(('POST', 'HTTP://X.example/a;p?zx=1&q=a+b%20%c3%a9&e&*=~#')).$2,
      'http://X.example/a;p?zx=*&q=a+b+%C3%A9&e=&*=~',
    );
    // An encoded token name is the same key.
    expect(shape(('GET', 'https://x/?f%2Esid=1')).$2, 'https://x/?f.sid=*');
  });

  test('escapes that are not UTF-8 never make two URLs one', () {
    const a = ('POST', 'https://x/?zx=1&q=%FF');
    expect(shape(a).$2, 'https://x/?zx=*&q=%FF');
    expect(same(a, ('POST', 'https://x/?zx=2&q=%FE')), isFalse);
    expect(same(a, ('POST', 'https://x/?zx=2&q=%EF%BF%BD')), isFalse);
    expect(
      same(
        ('POST', 'https://x/?zx=1&q=\ud800'),
        ('POST', 'https://x/?zx=2&q=\udc00'),
      ),
      isFalse,
    );
  });

  test('a URL that does not parse gets no masking', () {
    const bad = ('POST', 'https://[x/?zx=1');
    expect(shape(bad), bad);
  });

  test('the guard lets the granted call through once', () {
    final cdp = FakeCdp();
    final guard = Guard(cdp, cdp.clock)..begin([('POST', run1)]);
    guard
      ..handle(paused('POST', run2, rid: 'a'))
      // Spent: once.
      ..handle(
        paused(
          'POST',
          run2.replaceAll('_reqid=143407', '_reqid=243407'),
          rid: 'b',
        ),
      )
      ..handle(paused('POST', run2.replaceAll('cDRQgf', 'xYz'), rid: 'c'));
    expect(cdp.methods().where((m) => m.startsWith('Fetch.')), [
      'Fetch.continueRequest',
      'Fetch.failRequest',
      'Fetch.failRequest',
    ]);
    expect(guard.end(), hasLength(2));
  });

  test('a replay drops a grant sent with other tokens', () {
    const grant = Grant(
      0,
      click: false,
      requests: [('POST', run1), ('POST', 'https://x.example/a')],
    );
    expect(spent.without(grant, [('POST', run2)]).requests, [
      ('POST', 'https://x.example/a'),
    ]);
  });
}
