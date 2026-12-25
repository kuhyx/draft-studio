// Denials kept per draft until cleared (kuhy, 2026-11-27: the robofolks chat
// preflight carded every walk), and remembered across fix runs and walks.
import 'package:draft_studio_server/src/capture/denials.dart';
import 'package:draft_studio_server/src/capture/reuse.dart';
import 'package:draft_studio_server/src/capture/service.dart';
import 'package:draft_studio_server/src/capture/volatile.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:test/test.dart';

import '../support/temp.dart';
import 'service_rig.dart';

const Request imp = ('POST', 'https://api.panel.example/impersonates/1');
const Request chat = ('POST', 'https://robofolks.panel.example/request');
final Request preChat = ('OPTIONS', chat.$2);
const Request save = ('POST', 'https://panel.example/api/save');
const Json spec = {
  'url': 'https://panel.example/shares',
  'name': 'chat',
  'steps': [
    {'click': 'Domeny'},
  ],
  'highlight': 'Lista',
};
const Json loginAs = {
  'url': 'https://panel.example/shares',
  'name': 'login-as',
  'steps': [
    {'click': 'ZALOGUJ JAKO'},
  ],
  'highlight': 'Domeny',
};

List<Object?> pairs(Json listing) => [
  for (final d in listing['denials']! as List<Object?>) (d! as Json)['request'],
];

Json clear(List<Request> picked) => {
  'clear': [for (final pair in picked) row(pair)],
};

void main() {
  setUp(ownEnvironment);

  // What every run's click sends.
  late List<Request> sends;
  late Rig r;

  Rig chatRig([List<Request>? sent]) {
    sends = sent ?? [preChat];
    return r = Rig(
      () => ShotPage(
        ['Domeny', 'Lista'],
        effects: {
          'Domeny': [...sends],
        },
      ),
    );
  }

  /// The first run cards the chat request, kuhy denies it: the card's id.
  Future<String> denied() async {
    final rid = idOf(await r.card(spec));
    expect((await r.svc.deny(rid)).$1, 200);
    return rid;
  }

  List<Object?> listed() => pairs(r.svc.listDenials(r.did).$2);

  String path() => '/api/drafts/${r.did}/denials';

  test('a new walk of the draft fails it with no card', () async {
    chatRig();
    await denied();
    final (status, body) = await r.capture(spec);
    expect(status, 200);
    expect(body, contains('asset'));
    expect(r.waiting(), isEmpty);
    expect(r.allowed(), isNot(contains(preChat)));
  });

  test('it outlives a restart, another draft still cards it', () async {
    chatRig();
    await denied();
    final fresh = CaptureService(
      r.store,
      launcher: r.launcher,
      clock: () => 1e12,
    );
    expect((await fresh.capture(r.did, spec)).$1, 200);
    final other = await fresh.capture(r.draft(), spec);
    expect(other.$1, 409);
    expect(requestOf(other)['blocked'], [row(preChat)]);
  });

  test('a denied write takes its preflight along', () async {
    chatRig([chat]);
    await denied();
    sends = [preChat];
    expect((await r.capture(spec)).$1, 200);
    expect(listed(), [row(chat), row(preChat)]); // the twin is its own row
  });

  test('the listing says when, a clear brings the card back', () async {
    chatRig();
    await denied();
    final (status, out) = await r.call('GET', path());
    expect(status, 200);
    expect(pairs(out as Json), [row(preChat)]);
    final first = (out['denials']! as List<Object?>).first! as Json;
    expect(first['denied'], isA<double>());
    final cleared = await r.call('POST', path(), {
      'clear': [
        ['options', preChat.$2],
      ],
    });
    expect(cleared.$1, 200);
    expect(cleared.$2, {'denials': <Object>[]});
    expect((await r.capture(spec)).$1, 409);
  });

  test('clear all, and a write clears its twin', () async {
    chatRig([chat]);
    await denied();
    sends = [preChat];
    final one = await r.call('POST', path(), clear([chat]));
    expect(one.$2, {'denials': <Object>[]});
    expect((await r.capture(spec)).$1, 409);
    Denials(r.store)
        .add(r.did, [chat, preChat, ('SUBMIT', 'https://panel.example/f')]);
    final all = await r.call('POST', path(), {'clear': 'all'});
    expect(all.$2, {'denials': <Object>[]});
  });

  test('a bad clear is refused and changes nothing', () async {
    chatRig();
    await denied();
    for (final body in <Object>[
      <String, Object?>{},
      {'clear': 'some'},
      {'clear': <Object>[]},
      {
        'clear': [
          ['POST'],
        ],
      },
      <Object>[],
    ]) {
      final (status, out) = await r.call('POST', path(), body);
      expect(status, 400);
      expect(out, {'error': 'bad-clear'});
    }
    expect(listed(), [row(preChat)]);
  });

  test('a partial grant lifts the picked pair only', () async {
    chatRig([chat, save]);
    Denials(r.store).add(r.did, [save]);
    final card = await r.card(spec);
    expect(card['blocked'], [row(chat)]);
    // A clear raced it back in: the grant kuhy makes now wins.
    Denials(r.store).add(r.did, [chat]);
    final (status, _) = await r.svc.grant(
      idOf(card),
      body: {
        'allow': [row(chat)],
      },
    );
    expect(status, 200);
    expect(listed(), [
      row(save),
      ['OPTIONS', save.$2],
    ]);
    expect(r.allowed(), contains(chat));
  });

  test('picking the preflight keeps the write denied', () async {
    chatRig([preChat, chat]);
    final rid = idOf(await r.card(spec));
    final (status, _) = await r.svc.grant(
      rid,
      body: {
        'allow': [row(preChat)],
      },
    );
    expect(status, 200);
    expect(listed(), [row(chat)]);
    expect(r.allowed(), contains(preChat));
  });

  group('a walk that was partly granted', () {
    var now = 1000.0;

    setUp(() {
      now = 1000;
      r = Rig(
        () => ShotPage(
          ['ZALOGUJ JAKO', 'Domeny'],
          effects: {
            'ZALOGUJ JAKO': [imp, chat],
          },
        ),
        clock: () => now,
      );
    });

    /// kuhy allows the impersonation only: the card's id.
    Future<String> partly() async {
      final rid = idOf(await r.card(loginAs));
      final (status, _) = await r.svc.grant(
        rid,
        body: {
          'allow': [row(imp)],
        },
      );
      expect(status, 200);
      return rid;
    }

    test('a fix run does not card the denied pair again', () async {
      final rid = await partly();
      final (status, body) = await r.capture(loginAs, follows: rid);
      expect(status, 200);
      expect(body, contains('asset'));
      expect(r.waiting(), isEmpty);
      expect(r.allowed(), contains(imp));
      expect(r.allowed(), isNot(contains(chat)));
      expect(r.allowed(), isNot(contains(preChat)));
    });

    test('a full deny is remembered too', () async {
      final rid = idOf(await r.card(loginAs));
      expect((await r.svc.deny(rid)).$1, 200);
      expect((await r.capture(loginAs, follows: rid)).$1, 200);
      expect(r.waiting(), isEmpty);
      expect(r.allowed(), isNot(contains(imp)));
      expect(r.allowed(), isNot(contains(chat)));
    });

    test('a denial outlives the grant window', () async {
      final rid = await partly();
      now += reuseS;
      final card = await r.card(loginAs, follows: rid);
      expect(card['blocked'], [row(imp)]);
    });

    test('a new walk and another draft', () async {
      final rid = await partly();
      // The grant is not reused, the denial is.
      expect((await r.card(loginAs))['blocked'], [row(imp)]);
      final other = await r.capture(loginAs, follows: rid, draftId: r.draft());
      expect(other.$1, 409);
      expect(requestOf(other)['blocked'], contains(equals(row(chat))));
    });

    test('a remembered denial is never written into a card', () async {
      final rid = await partly();
      const t = ('POST', 'https://x.example/t');
      r.launcher.make = () => ShotPage(
        ['ZALOGUJ JAKO', 'Domeny'],
        effects: {
          'ZALOGUJ JAKO': [chat, t],
        },
      );
      final card = await r.card(loginAs, follows: rid);
      expect(card['blocked'], [row(t)]);
      expect(card['denials'], isEmpty);
    });

    test('a denied click is not kept', () async {
      r.launcher.make = () => ShotPage(['Zakończ udostępnianie', 'Domeny']);
      final end = {
        ...loginAs,
        'steps': [
          {'click': 'Zakończ udostępnianie'},
        ],
      };
      final rid = idOf(await r.card(end));
      expect((await r.svc.deny(rid)).$1, 200);
      expect(listed(), isEmpty);
      expect((await r.capture(end)).$1, 409);
    });
  });
}
