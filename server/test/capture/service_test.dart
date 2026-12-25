// One capture at a time, refusals become permission requests.
import 'dart:async';
import 'dart:io';

import 'package:draft_studio_server/src/capture/errors.dart' as errors;
import 'package:draft_studio_server/src/capture/pending.dart';
import 'package:draft_studio_server/src/capture/service.dart';
import 'package:draft_studio_server/src/capture/spec.dart';
import 'package:draft_studio_server/src/capture/volatile.dart';
import 'package:draft_studio_server/src/held.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/store.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/capture_fakes.dart';
import '../support/temp.dart';
import 'service_rig.dart';

const Json spec = {
  'url': 'https://panel.example/',
  'name': 'dns-1',
  'steps': [
    {'click': 'Zapłać'},
  ],
  'highlight': 'Done',
};
const Json noSteps = {
  'url': 'https://panel.example/',
  'name': 'dns-1',
  'steps': <Object>[],
  'highlight': 'Done',
};
const Request pay = ('POST', 'https://panel.example/pay');

ShotPage payPage() => ShotPage(['Zapłać', 'Done']);

/// Waits in `goto` until [gate] opens.
class SlowPage extends ShotPage {
  new(this.gate, this.inside) : super(['Zapłać', 'Done']);

  final Completer<void> gate;
  final Completer<void> inside;

  @override
  Future<void> goto(String url) async {
    if (!inside.isCompleted) inside.complete();
    await gate.future;
    await super.goto(url);
  }
}

void main() {
  setUp(ownEnvironment);

  test('a capture saves an asset', () async {
    final r = Rig(() => ShotPage(['Done']));
    final (status, body) = await r.capture(noSteps);
    expect(status, 200);
    final asset = body['asset']! as String;
    expect(asset, allOf(startsWith('dns-1-'), endsWith('.png')));
    expect(body['md'], '![](assets/$asset)');
    expect([for (final a in r.store.listAssets(r.did)) a['name']], [asset]);
  });

  test('the life of a permission', () async {
    final r = Rig(
      () => ShotPage(
        ['Zapłać', 'Done'],
        effects: {
          'Zapłać': [pay],
        },
      ),
    );
    final first = await r.card(spec);
    expect(r.svc.shot(idOf(first)).$1, 200);
    // Granting the click lets it through; its POST is a new request.
    final granted = await r.svc.grant(idOf(first), body: <String, Object?>{});
    expect(granted.$1, 409);
    final second = requestOf(granted);
    expect(second['reason'], 'request');
    expect(second['grants'], isEmpty);
    expect((second['allow']! as Json)['click'], isTrue);
    expect(await r.svc.grant(idOf(first)), notPending);
    final (status, body) = await r.svc.grant(idOf(second));
    expect(status, 200);
    expect(body['asset'], startsWith('dns-1-'));
    expect(r.launcher.runs, 3);
    expect(r.waiting(), isEmpty);
  });

  test('a denied click shoots the page before it', () async {
    final r = Rig(payPage);
    final rid = idOf(await r.card(spec));
    final (status, body) = await r.svc.deny(rid);
    expect(status, 200);
    expect(body['asset'], startsWith('dns-1-'));
    expect(r.launcher.runs, 2);
    expect(await r.svc.grant(rid), notPending);
    expect(await r.svc.deny(rid), notPending);
    expect(await r.svc.deny('0123456789abcdef'), notFound);
  });

  test('a denied request goes on and asks only for something new', () async {
    const track = ('POST', 'https://panel.example/track');
    final r = Rig(
      () => ShotPage(
        ['Domeny', 'Zapłać', 'Done'],
        effects: {
          'Domeny': [track],
          'Zapłać': [pay],
        },
      ),
    );
    final first = await r.card({
      ...spec,
      'steps': [
        {'click': 'Domeny'},
        {'click': 'Zapłać'},
      ],
    });
    expect(first['detail'], 'POST https://panel.example/track');
    final next = await r.svc.deny(idOf(first));
    expect(next.$1, 409);
    final second = requestOf(next);
    expect(second['stepText'], 'Zapłać');
    expect(second['denials'], [
      {
        'step': 0,
        'click': false,
        'requests': [row(track)],
      },
    ]);
    final (status, body) = await r.svc.deny(idOf(second));
    expect(status, 200);
    expect(body['asset'], startsWith('dns-1-'));
    expect(r.launcher.runs, 3);
    expect(r.waiting(), isEmpty);
  });

  test('a decision on a busy profile keeps the request', () async {
    final r = Rig(payPage);
    final rid = idOf(await r.card(spec));
    r.launcher.held = true;
    expect(await r.svc.deny(rid), busy);
    expect(await r.svc.grant(rid), busy);
    expect([for (final c in r.waiting()) (c! as Json)['id']], [rid]);
    r.launcher.held = false;
    expect((await r.svc.deny(rid)).$1, 200);
  });

  test('named failures', () async {
    for (final (error, status, code) in <(Object, int, String)>[
      (errors.NoChromium(), 503, 'no-chromium'),
      (errors.CaptureTimeout(), 504, 'timeout'),
      (errors.ProfileBusy(), 409, 'profile-busy'),
    ]) {
      final r = Rig(payPage)..launcher.make = () => error;
      final (got, body) = await r.capture(spec);
      expect(got, status);
      expect(body, {'error': code});
    }
  });

  test('login required carries the origin', () async {
    final r = Rig(() => ShotPage([])..password = true);
    final (status, body) = await r.capture(spec);
    expect(status, 409);
    expect(body, {
      'error': 'login-required',
      'origin': 'https://panel.example',
      'url': spec['url'],
    });
  });

  test('a bad spec and an unknown draft start no browser', () async {
    final r = Rig(payPage);
    final (status, body) = await r.capture({'url': 'file:///x', 'name': 'a'});
    expect(status, 400);
    expect(body, {'error': 'bad-spec', 'detail': 'url'});
    await expectLater(
      r.capture(spec, draftId: 'nosuchdraft'),
      throwsA(isA<DraftNotFound>()),
    );
    expect(r.launcher.runs, 0);
  });

  test('bad image bytes are named', () async {
    // FakePage's screenshot is not a whole PNG.
    final r = Rig(payPage)..launcher.make = () => FakePage(['Done']);
    final (status, body) = await r.capture(noSteps);
    expect(status, 502);
    expect(body, {'error': 'bad-image'});
  });

  group('one capture at a time', () {
    late Completer<void> gate;
    late Completer<void> inside;
    late Rig r;

    setUp(() {
      gate = Completer();
      inside = Completer();
      r = Rig(payPage);
    });

    /// A first capture that sits in `goto` until the gate opens.
    Future<Reply> running() async {
      final make = r.launcher.make;
      r.launcher.make = () => SlowPage(gate, inside);
      final first = r.capture(noSteps);
      await inside.future;
      r.launcher.make = make;
      return await first;
    }

    test('a second one is refused', () async {
      final slow = running();
      await inside.future;
      expect(await r.capture(spec), busy);
      gate.complete();
      expect((await slow).$1, 200);
    });

    test('a waiter that gives up runs nothing', () async {
      final slow = running();
      await inside.future;
      final waited = await r.svc.capture(
        r.did,
        spec,
        wait: const Duration(milliseconds: 20),
      );
      expect(waited, busy);
      gate.complete();
      await slow;
      // The queue is free again and the abandoned run never happened.
      await pumpEventQueue();
      expect((await r.capture(noSteps)).$1, 200);
      expect(r.launcher.runs, 2);
    });

    test('a waiter runs after the one before', () async {
      final slow = running();
      await inside.future;
      final queued = r.svc.capture(
        r.did,
        noSteps,
        wait: const Duration(seconds: 30),
      );
      gate.complete();
      expect((await slow).$1, 200);
      expect((await queued).$1, 200);
      expect(r.launcher.runs, 2);
    });

    test('a resumed grant waits for the running capture', () async {
      final rid = idOf(await r.card(spec));
      r.svc.pending.claim(rid); // a restart cut its run
      final slow = running();
      await inside.future;
      final resumed = r.svc.grant(rid, resume: true);
      gate.complete();
      expect((await slow).$1, 200);
      expect((await resumed).$1, 200);
      expect(r.launcher.runs, 3);
    });

    test('an unexpected error reaches the waiter', () async {
      final slow = running();
      await inside.future;
      r.launcher.make = () => StateError('boom');
      final queued = expectLater(
        r.svc.capture(r.did, spec, wait: const Duration(seconds: 30)),
        throwsStateError,
      );
      gate.complete();
      await slow;
      await queued;
    });

    test('two grants of one card: exactly one runs', () async {
      final rid = idOf(await r.card(spec));
      r.launcher.make = () => SlowPage(gate, inside);
      final first = r.svc.grant(rid);
      final second = r.svc.grant(rid);
      await inside.future;
      expect(await second, busy);
      gate.complete();
      expect((await first).$1, 200);
      expect(r.launcher.runs, 2);
      expect(await r.svc.grant(rid), notPending);
      expect(r.launcher.runs, 2);
    });
  });

  test('the default service has no chromium in tests', () async {
    final store = tempStore();
    final svc = CaptureService(store);
    final did = store.create('text')['id']! as String;
    final (status, body) = await svc.capture(did, spec);
    expect(status, 503);
    expect(body, {'error': 'no-chromium'});
  });

  test('a granted request is re-sent only by its walk', () async {
    const a = ('POST', 'https://panel.example/a');
    const b = ('POST', 'https://panel.example/b');
    final r = Rig(
      () => ShotPage(
        ['A', 'B', 'Done'],
        effects: {
          'A': [a],
          'B': [b],
        },
      ),
    );
    var reply = await r.capture({
      ...spec,
      'steps': [
        {'click': 'A'},
        {'click': 'B'},
      ],
    });
    final asked = <Object?>[];
    while (reply.$2['error'] == 'needs-permission') {
      asked.add(requestOf(reply)['step']);
      reply = await r.svc.grant(idOf(requestOf(reply)));
    }
    expect(reply.$2['asset'], startsWith('dns-1-'));
    // A is approved once and sent by both re-runs of this walk.
    expect(asked, [0, 1]);
    final sentA = [
      for (final page in r.pages)
        for (final c in page.calls)
          if (c[0] == 'click' && c[1] == 'A')
            if ((c[3]! as List<Request>).contains(a)) c,
    ];
    expect(sentA, hasLength(2));
  });

  test('a start hardens and prunes, keeping what an answer waits on', () {
    final store = tempStore();
    final pending = PendingStore(store.root);
    final one = parse(spec);
    String seed(String status) {
      final rec = pending.create(
        'd',
        one,
        step: 0,
        reason: 'deny-list',
        detail: 'x',
        blocked: const [],
        grants: const [],
        shot: const [1],
      )..['status'] = status;
      final rid = rec['id']! as String;
      File(p.join(pending.dir, '$rid.json')).writeAsStringSync(encode(rec));
      return rid;
    }

    final keep = seed('pending');
    final drop = seed('denied');
    final cut = seed('granted');
    HeldStore(store).create({
      'draftId': store.create('text')['id'],
      'shots': {
        'a': {'state': 'pending', 'rid': cut},
      },
    });
    final profile = p.join(store.root, 'capture-profile');
    Directory(profile).createSync();
    Process.runSync('chmod', ['755', profile, pending.dir]);
    final svc = CaptureService(store);
    int mode(String dir) => Directory(dir).statSync().mode & 0x1FF;
    expect(mode(profile), 0x1C0);
    expect(mode(pending.dir), 0x1C0);
    expect([for (final r in svc.pending.listPending()) r['id']], [keep]);
    expect(File(p.join(pending.dir, '$drop.png')).existsSync(), isFalse);
    expect(svc.pending.record(cut)['status'], 'granted');
  });

  test('a start creates both dirs private', () {
    final store = tempStore();
    final svc = CaptureService(store);
    for (final dir in [
      p.join(store.root, 'capture-profile'),
      svc.pending.dir,
    ]) {
      expect(Directory(dir).statSync().mode & 0x1FF, 0x1C0);
    }
  });
}
