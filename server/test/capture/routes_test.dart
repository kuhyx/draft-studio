// URL matching for the capture API, and walks driven through it.
import 'dart:typed_data';

import 'package:draft_studio_server/src/capture/routes.dart' as routes;
import 'package:draft_studio_server/src/capture/service.dart';
import 'package:draft_studio_server/src/capture/volatile.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/store.dart';
import 'package:test/test.dart';

import '../support/imgdata.dart';
import '../support/temp.dart';
import 'service_rig.dart';

const main_ = 'https://panel.example/your-data/shares';
const Request impersonate = ('POST', 'https://panel.example/api/impersonate');
const Request track = ('POST', 'https://panel.example/api/track');

/// Distinct shots, distinct assets.
class Panel extends ShotPage {
  new()
    : super(
        ['Domeny'],
        effects: {
          'ZALOGUJ JAKO': [impersonate],
          'Domeny': [track],
        },
        scopes: {
          'GABINET': ['ZALOGUJ JAKO', 'ZAKOŃCZ UDOSTĘPNIANIE'],
        },
      );

  @override
  Future<Uint8List> screenshot() async => png(width: calls.length);
}

Json walk([List<Json> more = const []]) => {
  'url': main_,
  'name': 'renew',
  'steps': [
    {
      'shot': {
        'name': 'login',
        'fresh': true,
        'url': 'https://panel.example/security/login',
      },
    },
    {
      'click': {'text': 'ZALOGUJ JAKO', 'within': 'GABINET'},
    },
    {
      'shot': {'name': 'dashboard', 'highlight': 'Domeny'},
    },
    ...more,
  ],
};

void main() {
  setUp(ownEnvironment);

  test('matches every path it answers', () {
    for (final path in [
      routes.pending,
      '/api/drafts/a/capture',
      '/api/captures/a/grant',
      '/api/captures/a/deny',
      '/api/captures/a/shot',
      '/api/drafts/a/denials',
    ]) {
      expect(routes.matches(path), isTrue, reason: path);
    }
    expect(routes.matches('/api/drafts/a/b/capture'), isFalse);
    expect(routes.matches('/api/drafts/a'), isFalse);
  });

  test('a decision is a POST of grant or deny', () {
    expect(routes.decision('POST', '/api/captures/r/grant'), ('grant', 'r'));
    expect(routes.decision('POST', '/api/captures/r/deny'), ('deny', 'r'));
    expect(routes.decision('POST', '/api/captures/r/shot'), isNull);
    expect(routes.decision('GET', '/api/captures/r/grant'), isNull);
    expect(routes.decision('POST', routes.pending), isNull);
  });

  test('bad requests', () async {
    final r = Rig(() => ShotPage([]));
    const rid = '0123456789abcdef';
    Future<void> gone(String method, String path, [Object? body]) async {
      expect(await r.call(method, path, body), notFound, reason: path);
    }

    await expectLater(
      r.call('POST', '/api/drafts/nosuchdraft/capture', walk()),
      throwsA(isA<DraftNotFound>()),
    );
    final (status, body) = await r.call(
      'POST',
      '/api/drafts/${r.did}/capture',
      {'url': 'file:///x', 'name': 'a'},
    );
    expect(status, 400);
    expect(body, {'error': 'bad-spec', 'detail': 'url'});
    await gone('GET', '/api/drafts/${r.did}/capture');
    await gone('POST', '/api/captures/$rid/grant', <String, Object?>{});
    await gone('POST', '/api/captures/$rid/deny');
    await gone('GET', '/api/captures/$rid/shot');
    await gone('POST', routes.pending);
    await gone('GET', '/api/captures/$rid/deny');
    await gone('GET', '/api/nothing');
    await gone('GET', '/api/drafts/nosuchdraft/denials');
    await gone('POST', '/api/drafts/nosuchdraft/denials', {'clear': 'all'});
    await gone('PUT', '/api/drafts/${r.did}/denials', <String, Object?>{});
  });

  test('one grant, then every shot lands from one run', () async {
    final r = Rig(Panel.new);
    final asked = await r.call('POST', '/api/drafts/${r.did}/capture', walk());
    expect(asked.$1, 409);
    final card = (asked.$2 as Json)['request']! as Json;
    expect(card['step'], 1);
    expect(card['stepText'], 'ZALOGUJ JAKO within „GABINET”');
    final shot = await r.call('GET', '/api/captures/${idOf(card)}/shot');
    expect(shot.$1, 200);
    expect(shot.$2, isA<Uint8List>());
    final (status, body) = await r.call(
      'POST',
      '/api/captures/${idOf(card)}/grant',
    );
    expect(status, 200);
    final shots = (body as Json)['shots']! as List<Object?>;
    expect(names((status, body)), ['login', 'dashboard']);
    for (final row in shots.cast<Json>()) {
      expect(row['asset'], startsWith('${row['name']}-'));
      expect(row['md'], '![](assets/${row['asset']})');
    }
    expect(r.launcher.runs, 2);
    final listed = await r.call('GET', routes.pending);
    expect(listed.$2, {'requests': <Object>[]});
  });

  test('a later card does not ask for the earlier grant again', () async {
    final r = Rig(Panel.new);
    final card = await r.card(
      walk([
        {'click': 'Domeny'},
      ]),
    );
    final next = requestOf(await r.svc.grant(idOf(card)));
    expect(next['step'], 3);
    expect(next['grants'], isEmpty); // kept in the ledger, not here
    final reply = await r.svc.grant(idOf(next));
    expect(reply.$1, 200);
    expect(names(reply), ['login', 'dashboard']);
    expect(r.waiting(), isEmpty);
  });

  test('a denied impersonation still returns the shots', () async {
    final r = Rig(Panel.new);
    final card = await r.card(walk());
    final (status, body) = await r.call(
      'POST',
      '/api/captures/${idOf(card)}/deny',
    );
    expect(status, 200);
    expect(names((status, body as Json)), ['login', 'dashboard']);
  });

  test('a walk that fails keeps the shots it took', () async {
    final r = Rig(Panel.new);
    final spec = walk([
      {'wait': 'Brak'},
    ]);
    final card = await r.card(spec);
    final (status, body) = await r.svc.grant(idOf(card));
    expect(status, 422);
    expect(body['error'], 'no-target');
    expect(names((status, body)), ['login', 'dashboard']);
    expect(r.store.listAssets(r.did), hasLength(2));
  });

  test('shots that cannot be kept are lost, the failure is answered', () async {
    // ShotPage.new gives whole PNGs; FakePage-like bytes do not decode.
    final r = Rig(Broken.new);
    final card = await r.card(
      walk([
        {'wait': 'Brak'},
      ]),
    );
    final (status, body) = await r.svc.grant(idOf(card));
    expect(status, 422);
    expect(body.containsKey('shots'), isFalse);
    final (got, out) = await r.svc.grant(idOf(await r.card(walk())));
    expect(got, 502);
    expect(out, {'error': 'bad-image'});
  });

  test('a too large shot is a 413', () async {
    final r = Rig(Huge.new);
    final (status, body) = await r.svc.grant(idOf(await r.card(walk())));
    expect(status, 413);
    expect(body, {'error': 'too-large'});
  });
}

class Broken extends Panel {
  @override
  Future<Uint8List> screenshot() async => Uint8List.fromList([0x89, 0x50]);
}

class Huge extends Panel {
  @override
  Future<Uint8List> screenshot() async =>
      Uint8List(21 * 1024 * 1024)..setAll(0, png());
}
