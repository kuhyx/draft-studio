// A grant is reused by every re-run of its own walk for 10 minutes, a denial is
// kept for the draft (kuhy, 2026-11-27), on a fake clock.
import 'package:draft_studio_server/src/capture/policy.dart';
import 'package:draft_studio_server/src/capture/reuse.dart';
import 'package:draft_studio_server/src/capture/service.dart';
import 'package:draft_studio_server/src/capture/spent.dart';
import 'package:draft_studio_server/src/capture/volatile.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:test/test.dart';

import '../support/temp.dart';
import 'service_rig.dart';

const shares = 'https://panel.example/your-data/shares';
const Request impersonate = (
  'POST',
  'https://panel.example/api/impersonate?id=1',
);
const Request track = ('POST', 'https://panel.example/api/track');
const Json loginAs = {
  'click': {'text': 'ZALOGUJ JAKO', 'within': 'GABINET'},
};

ShotPage page({
  Request sends = impersonate,
  List<String> texts = const ['Domeny'],
}) => ShotPage(
  [...texts],
  effects: {
    'ZALOGUJ JAKO': [sends],
    'Domeny': [track],
  },
  scopes: {
    'GABINET': ['ZALOGUJ JAKO'],
  },
);

Json spec({
  List<Json> after = const [],
  String highlight = 'Domeny',
  Json click = loginAs,
}) => {
  'url': shares,
  'name': 'renew',
  'steps': [
    click,
    ...after,
    {
      'shot': {'name': 'dashboard', 'highlight': highlight},
    },
  ],
};

final Json domeny = spec(
  after: [
    {'click': 'Domeny'},
  ],
);

void main() {
  var now = 1000.0;
  late Rig r;

  setUp(() {
    ownEnvironment();
    now = 1000;
    r = Rig(page, clock: () => now);
  });

  /// First run asks, kuhy grants, the re-run errors (a fix run corrects it).
  Future<String> granted() async {
    final card = await r.card(spec(highlight: 'Brak'));
    expect(card['detail'], '${impersonate.$1} ${impersonate.$2}');
    final (status, body) = await r.svc.grant(idOf(card));
    expect(status, 422);
    expect(body['error'], 'no-target');
    return idOf(card);
  }

  test('every fix run reuses the grant without a card', () async {
    final rid = await granted();
    final reply = await r.capture(spec(), follows: rid);
    expect(reply.$1, 200);
    expect(names(reply), ['dashboard']);
    now += reuseS - 1;
    final moved = spec(
      after: [
        {'wait': 'Domeny'},
      ],
    );
    expect((await r.capture(moved, follows: rid)).$1, 200);
    expect(r.waiting(), isEmpty);
  });

  test('a fix that rewrites the aim still reuses it', () async {
    final rid = await granted();
    r.launcher.make = () => page(texts: ['Domeny', 'ZALOGUJ JAKO']);
    const aim = {
      'click': {'text': 'ZALOGUJ JAKO', 'nth': 1},
    };
    expect((await r.capture(spec(click: aim), follows: rid)).$1, 200);
  });

  for (final grant in [true, false]) {
    test('a later card re-runs with the grant (grant: $grant)', () async {
      final first = await r.card(domeny);
      final next = requestOf(await r.svc.grant(idOf(first)));
      expect(next['detail'], '${track.$1} ${track.$2}');
      final (status, _) = grant
          ? await r.svc.grant(idOf(next))
          : await r.svc.deny(idOf(next));
      expect(status, 200);
      expect(r.waiting(), isEmpty);
    });
  }

  test('another request is carded', () async {
    final rid = await granted();
    for (final sends in <Request>[
      ('POST', 'https://panel.example/api/impersonate?id=2'),
      ('PUT', impersonate.$2),
    ]) {
      r.launcher.make = () => page(sends: sends);
      final card = await r.card(spec(), follows: rid);
      expect(card['detail'], '${sends.$1} ${sends.$2}');
    }
  });

  test('after ten minutes it is carded again', () async {
    final first = await r.card(domeny);
    final next = requestOf(await r.svc.grant(idOf(first)));
    now += reuseS;
    final again = await r.svc.grant(idOf(next));
    expect(again.$2['error'], 'needs-permission');
    expect(requestOf(again)['step'], 0);
  });

  test('another walk or draft is carded', () async {
    final rid = await granted();
    final other = idOf(await r.card(spec(highlight: 'Brak')));
    expect((await r.capture(spec(), follows: other)).$1, 409);
    expect((await r.capture(spec())).$1, 409); // follows no grant
    expect((await r.capture(spec(), follows: '')).$1, 409);
    expect((await r.capture(spec(), follows: '0' * 16)).$1, 409);
    final elsewhere = await r.capture(spec(), follows: rid, draftId: r.draft());
    expect(elsewhere.$1, 409);
  });

  test('a follow of a later card stays in the first walk', () async {
    final first = await r.card(domeny);
    final next = requestOf(await r.svc.grant(idOf(first)));
    expect((await r.capture(spec(), follows: idOf(next))).$1, 200);
  });

  test('a denied request stays failed on a fix run', () async {
    final rid = idOf(await r.card(spec(highlight: 'Brak')));
    expect((await r.svc.deny(rid)).$1, 422);
    expect((await r.capture(spec(), follows: rid)).$1, 200);
    expect(r.allowed(), isNot(contains(impersonate)));
  });

  test("a card on a fix run holds only kuhy's own grants", () async {
    final rid = await granted();
    final card = await r.card(domeny, follows: rid);
    expect(card['detail'], '${track.$1} ${track.$2}');
    expect(card['grants'], isEmpty);
    expect((card['allow']! as Json)['requests'], [row(track)]);
  });

  test('a write a cut run already sent is not sent again', () async {
    final rid = idOf(await r.card(spec()));
    r.svc.pending
      ..claim(rid)
      ..spend(rid, impersonate);
    final (status, _) = await r.svc.grant(rid, resume: true);
    expect(status, 200);
    expect(r.allowed(), isNot(contains(impersonate)));
    expect(r.waiting(), isEmpty);
  });

  test('a resumed deny runs again', () async {
    final rid = idOf(await r.card(spec()));
    r.svc.pending.deny(rid);
    expect((await r.svc.deny(rid, resume: true)).$1, 200);
    expect(await r.svc.grant(rid, resume: true), notPending);
  });

  test('a write is journalled as it leaves, so a resume skips it', () async {
    final rid = idOf(await r.card(spec()));
    r.launcher.make = Writing.new;
    expect((await r.svc.grant(rid)).$1, 200);
    expect(r.svc.pending.record(rid)['sent'], [row(impersonate)]);
  });
}

/// Its click writes, telling the journal first as the guard does.
class Writing extends ShotPage {
  new()
    : super(
        ['Domeny'],
        scopes: {
          'GABINET': ['ZALOGUJ JAKO'],
        },
      );

  @override
  Future<List<Request>> click(
    Target target, {
    required bool allowSubmit,
    required List<Request> allowed,
  }) async {
    if (allowed.contains(impersonate)) note(impersonate);
    return await super.click(
      target,
      allowSubmit: allowSubmit,
      allowed: allowed,
    );
  }
}
