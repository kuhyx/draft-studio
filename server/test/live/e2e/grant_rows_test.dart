/// `tests/e2e/test_grant_rows.py`: a card that blocks three writes shows a row
/// for each; send stays off until every row is decided, and sends a grant that
/// holds exactly the allowed pair; then the proposal lands with its shot.
@Tags(['live'])
library;

import 'dart:convert';

import '../../support/held_rig.dart' show save, url;
import 'cardenv.dart';
import 'paint.dart';

const _pairs = [
  ('POST', '${url}api/impersonate'),
  ('POST', '${url}chat/messages'),
  ('POST', '${url}collect'),
];

/// `success` and `danger` of the design system's palette.
const _success = (0x8A, 0x9A, 0x3C);
const _danger = (0xE2, 0x58, 0x5F);

/// Every grant and deny body the page posts, in order (its own fetch, wrapped).
const _spy = r'''
(() => {
  window.__grants = [];
  const real = window.fetch;
  window.fetch = async (input, init) => {
    const url = String(input?.url ?? input);
    if (/\/api\/captures\/[^/]+\/(grant|deny)$/.test(url)) {
      const body = init?.body ?? null;
      window.__grants.push([url,
        body === null || typeof body === 'string'
          ? body : await new Response(body).text()]);
    }
    return real(input, init);
  };
})()''';

void main() {
  late CardEnv card;
  setUpAll(() async => card = await CardEnv.start());
  tearDownAll(() async => await card.close());

  test(
    'one allowed and two denied: exactly the allowed pair is sent',
    () async {
      card.launcher.make = () =>
          BigShot(['Zapisz'], effects: {'Zapisz': _pairs});
      final env = card.env;
      final b = env.b;
      final id = await heldDraft(env, save);
      final list = (await env.server.get('/api/drafts/$id/held'))! as Draft;
      final [hold as Draft] = list['held']! as List<Object?>;
      final [request as Draft] = hold['requests']! as List<Object?>;
      expect(request['blocked'], [
        for (final (method, address) in _pairs) [method, address],
      ]);
      // Each row names its request and has a deny and an allow.
      for (final side in ['allow', 'deny']) {
        await b.find('#$side', nth: 2);
        expect(await b.all(label: '#$side'), hasLength(3));
      }
      final rows = [
        for (final n in await b.all(label: 'POST $url', contains: true)) n.name,
      ];
      expect(rows, [
        for (final (method, address) in _pairs) '$method $address',
      ]);
      final shot = request['shot']! as String;
      await shotShown(env, shot);
      expect(b.requests, contains('${env.base}$shot'));
      Future<bool> isOff() async => (await b.find('#sendGrant')).disabled;
      expect(await isOff(), isTrue);
      await b.js(_spy);

      await b.click('#allow', nth: 1);
      await b.click('#deny');
      // One row is still open: no silent default.
      expect(await isOff(), isTrue);
      await b.click('#sendGrant');
      expect(await b.js('window.__grants.length'), 0);
      await b.click('#denyRest');
      // The dots between the two buttons for the rest and send, one for a row.
      final left = await b.find('#allowRest');
      final right = await b.find('#sendGrant');
      final bar = (
        x: left.x + left.w + 1,
        y: left.y,
        w: right.x - left.x - left.w - 2,
        h: left.h,
      );
      final dots = await b.seen((shot) {
        final found = [
          for (final dot in shot.words(bar))
            shot.at((dot.x + dot.w / 2).floor(), (bar.y + bar.h / 2).floor()),
        ];
        return found.length == 3 && !found.contains(shot.ground(bar))
            ? found
            : null;
      }, what: 'three dots');
      expect(dots, [_danger, _success, _danger]);
      expect(await isOff(), isFalse);
      await visibleTextOk(env);
      await shoot(env, 'grant-rows');

      await b.click('#sendGrant');
      await b.wait('window.__grants.length === 1', what: 'grant posted');
      final [sent as List<Object?>] =
          (await b.js('window.__grants'))! as List<Object?>;
      expect(sent.first, endsWith('/api/captures/${request['id']}/grant'));
      expect(jsonDecode(sent.last! as String), {
        'allow': [
          ['POST', '${url}chat/messages'],
        ],
      });
      await b.wait(
        "JSON.parse(document.body.dataset.hunks ?? '[]').length > 0",
        timeout: 15,
        what: 'released proposal shown',
      );
      await b.wait('!document.body.dataset.held', what: 'card gone');
      await b.gone('#held-${hold['id']}');
      expect((await env.inserts()).join('|'), contains('(assets/shot-1-'));
    },
  );
}
