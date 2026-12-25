// A partial grant (kuhy, 2026-11-27): only the picked blocked pairs are sent,
// the rest of the card stays blocked like a deny.
//
// The held-answer case of test_capture_partial.py needs the HTTP flow.
import 'package:draft_studio_server/src/capture/spec.dart';
import 'package:draft_studio_server/src/capture/volatile.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:test/test.dart';

import '../support/temp.dart';
import 'service_rig.dart';

const Request impersonate = (
  'POST',
  'https://api.panel.example/impersonates/1',
);
const Request chat = ('POST', 'https://robofolks.panel.example/request');
final Request preImp = ('OPTIONS', impersonate.$2);
final Request preChat = ('OPTIONS', chat.$2);
const Request later = ('POST', 'https://panel.example/api/later');
const Json spec = {
  'url': 'https://panel.example/shares',
  'name': 'login-as',
  'steps': [
    {'click': 'ZALOGUJ JAKO'},
  ],
  'highlight': 'Domeny',
};
final Json twoSteps = {
  ...spec,
  'steps': [
    {'click': 'ZALOGUJ JAKO'},
    {'click': 'Dalej'},
  ],
};

Rig rig([Map<String, List<Request>>? effects]) => Rig(
  () => ShotPage(
    ['ZALOGUJ JAKO', 'Dalej', 'Domeny'],
    effects:
        effects ??
        {
          'ZALOGUJ JAKO': [impersonate, chat],
        },
  ),
);

Json allow(List<Request> pairs) => {
  'allow': [for (final pair in pairs) row(pair)],
};

void main() {
  setUp(ownEnvironment);

  test('the card blocks both posts', () async {
    final card = await rig().card(spec);
    expect(card['blocked'], [row(impersonate), row(chat)]);
  });

  test('a subset grant sends only those', () async {
    final r = rig();
    final rid = idOf(await r.card(spec));
    final (status, body) = await r.svc.grant(rid, body: allow([impersonate]));
    expect(status, 200);
    expect(body['asset'], isNotEmpty);
    expect(r.allowed(), contains(impersonate));
    expect(r.allowed(), isNot(contains(chat)));
    expect(r.allowed(), contains(preImp)); // its preflight rides along
    expect(r.svc.pending.record(rid)['status'], 'granted');
    expect(r.waiting(), isEmpty);
  });

  test('no body or no allow key grants everything', () async {
    for (final body in <Object?>[
      null,
      <String, Object?>{},
      {'allow': null},
    ]) {
      final r = rig();
      final rid = idOf(await r.card(spec));
      expect((await r.svc.grant(rid, body: body)).$1, 200);
      expect(r.allowed(), containsAll([impersonate, chat]));
    }
  });

  test('a pair not blocked is 400 and the card stays', () async {
    final r = rig();
    final rid = idOf(await r.card(spec));
    for (final pairs in <List<Request>>[
      [('POST', 'https://elsewhere.example/x')],
      [impersonate, ('GET', impersonate.$2)],
    ]) {
      final (status, body) = await r.svc.grant(rid, body: allow(pairs));
      expect(status, 400);
      expect(body, {'error': 'not-blocked'});
    }
    expect(r.launcher.runs, 1);
    expect(r.svc.pending.record(rid)['status'], 'pending');
    final (status, _) = await r.svc.grant(
      rid,
      body: allow([('post', impersonate.$2)]),
    );
    expect(status, 200); // a method in any case
  });

  test('a malformed allow is 400', () async {
    final r = rig();
    final rid = idOf(await r.card(spec));
    for (final body in <Object>[
      <Object>[],
      'x',
      {'allow': <Object>[]},
      {'allow': 'POST'},
      {
        'allow': [
          ['POST'],
        ],
      },
      {
        'allow': [
          ['POST', 1],
        ],
      },
      {
        'allow': [7],
      },
    ]) {
      final (status, out) = await r.svc.grant(rid, body: body);
      expect(status, 400);
      expect(out, {'error': 'bad-allow'});
    }
    expect(r.svc.pending.record(rid)['status'], 'pending');
  });

  test('a denied pair is not carded again on a later step', () async {
    final r = rig({
      'ZALOGUJ JAKO': [impersonate, chat],
      'Dalej': [chat, later],
    });
    final rid = idOf(await r.card(twoSteps));
    final reply = await r.svc.grant(rid, body: allow([impersonate]));
    expect(reply.$1, 409);
    final next = requestOf(reply);
    expect(next['step'], 1);
    expect(next['blocked'], [row(later)]); // chat stays denied, never asked
    final denial = (next['denials']! as List<Object?>).first! as Json;
    expect(denial['requests'], [row(chat), row(preChat)]);
    // The next card's plain grant keeps the denial.
    expect((await r.svc.grant(idOf(next))).$1, 200);
    expect(r.allowed(), contains(later));
    expect(r.allowed(), isNot(contains(chat)));
  });

  test('a granted preflight is allowed, a denied one is not', () async {
    final r = rig({
      'ZALOGUJ JAKO': [preImp, preChat, impersonate, chat],
    });
    final card = await r.card(spec);
    expect(card['blocked'], hasLength(4));
    final (status, _) = await r.svc.grant(
      idOf(card),
      body: allow([impersonate]),
    );
    expect(status, 200);
    expect(r.allowed(), contains(preImp));
    expect(r.allowed(), isNot(contains(preChat)));
    expect(r.allowed(), isNot(contains(chat)));
  });

  test('a denied post denies its preflight too', () async {
    final r = rig({
      'ZALOGUJ JAKO': [impersonate, chat, preChat],
    });
    final rid = idOf(await r.card(spec));
    expect((await r.svc.grant(rid, body: allow([impersonate]))).$1, 200);
  });

  test('allowing a preflight alone keeps its post denied', () async {
    final r = rig({
      'ZALOGUJ JAKO': [preImp, impersonate],
    });
    final rid = idOf(await r.card(spec));
    expect((await r.svc.grant(rid, body: allow([preImp]))).$1, 200);
    expect(r.allowed(), contains(preImp));
    expect(r.allowed(), isNot(contains(impersonate)));
  });

  test('a submit has no preflight twin', () async {
    const form = ('SUBMIT', 'https://panel.example/f');
    final r = rig({
      'ZALOGUJ JAKO': [form, chat],
    });
    final rid = idOf(await r.card(spec));
    expect((await r.svc.grant(rid, body: allow([form]))).$1, 200);
    expect(r.allowed(), isNot(contains(('OPTIONS', form.$2))));
  });

  test('reuse covers only the granted pairs', () async {
    final r = rig();
    final rid = idOf(await r.card(spec));
    expect((await r.svc.grant(rid, body: allow([impersonate]))).$1, 200);
    final kept = r.svc.reuse.grants(rid, r.did, parse(spec), const []);
    expect(kept.single.requests.toSet(), {impersonate, preImp});
    // A fix run: the grant and the denial are both reused.
    expect((await r.capture(spec, follows: rid)).$1, 200);
    expect(r.allowed(), contains(impersonate));
    expect(r.allowed(), isNot(contains(chat)));
  });

  test('a click card has no requests to pick', () async {
    final r = Rig(
      () => ShotPage(
        ['Zapłać', 'Domeny'],
        effects: {
          'Zapłać': [chat],
        },
      ),
    );
    final rid = idOf(
      await r.card({
        ...spec,
        'steps': [
          {'click': 'Zapłać'},
        ],
      }),
    );
    final (status, body) = await r.svc.grant(rid, body: allow([chat]));
    expect(status, 400);
    expect(body, {'error': 'not-blocked'});
    expect((await r.svc.grant(rid)).$1, 409); // its POST is the next card
  });

  test('over the routes the body picks the pairs', () async {
    final r = rig();
    final rid = idOf(await r.card(spec));
    final path = '/api/captures/$rid/grant';
    final bad = await r.call(
      'POST',
      path,
      allow([('POST', 'https://x.example/')]),
    );
    expect(bad.$1, 400);
    expect(bad.$2, {'error': 'not-blocked'});
    expect((await r.call('POST', path, allow([impersonate]))).$1, 200);
    expect(r.allowed(), isNot(contains(chat)));
  });
}
