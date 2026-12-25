// The network guard over a scripted fake CDP connection: verdicts, preflights,
// writes still on their way.
import 'package:draft_studio_server/src/capture/errors.dart';
import 'package:draft_studio_server/src/capture/guard.dart';
import 'package:draft_studio_server/src/capture/spent.dart' as spent;
import 'package:draft_studio_server/src/capture/volatile.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:test/test.dart';

import '../support/capture_fakes.dart';

List<Object?> go(String rid, [String session = 's1']) => [
  'Fetch.continueRequest',
  session,
  {'requestId': rid},
];

List<Object?> no(String rid, [String session = 's1']) => [
  'Fetch.failRequest',
  session,
  {'requestId': rid, 'errorReason': 'BlockedByClient'},
];

/// An OPTIONS request paused with the CORS preflight header (none when
/// [announced] is null).
Json preflight(
  String? announced, [
  String name = 'Access-Control-Request-Method',
]) => paused(
  'OPTIONS',
  'https://api.x/v1/me',
  headers: {'Origin': 'https://panel.x', name: ?announced},
);

const Request api = ('POST', 'http://x/api');

void main() {
  late FakeCdp cdp;
  late Guard guard;

  setUp(() {
    cdp = FakeCdp();
    guard = Guard(cdp, cdp.clock);
  });

  Future<void> fire(String method, Json message) async =>
      await cdp.handlers[method]!(message);

  test('continues GETs and fails other methods before they are sent', () {
    guard
      ..handle(paused('GET', 'http://x/a'))
      ..handle(paused('POST', 'http://x/beacon', rid: 'r2'));
    expect(cdp.sent, [go('r1'), no('r2')]);
    expect(guard.background, [('POST', 'http://x/beacon')]);
    guard
      ..begin([api])
      ..handle(paused('POST', 'http://x/api', rid: 'r3'))
      ..handle(paused('POST', 'http://x/api', rid: 'r4'))
      ..handle(paused('delete', 'http://x/item', rid: 'r5'));
    expect(cdp.sent[2], go('r3'));
    expect(guard.end(), [api, ('DELETE', 'http://x/item')]);
    expect(guard.end(), isEmpty);
  });

  test('a grant only counts while its click is watched', () {
    guard
      ..begin([api])
      ..end()
      ..handle(paused('POST', 'http://x/api'))
      ..allowed = [api]
      ..handle(paused('POST', 'http://x/api', rid: 'r2'));
    expect(cdp.sent, [no('r1'), no('r2')]);
  });

  test('lets a CORS preflight for a read through', () {
    const name = 'Access-Control-Request-Method';
    for (final (announced, header) in [
      ('GET', name),
      ('HEAD', name),
      ('get', name),
      (' Head ', name),
      ('GET', name.toLowerCase()),
      ('GET', name.toUpperCase()),
    ]) {
      final cdp = FakeCdp();
      final guard = Guard(cdp, cdp.clock)
        ..begin([])
        ..handle(preflight(announced, header));
      expect(cdp.sent, [go('r1')], reason: '$announced $header');
      expect(guard.end(), isEmpty);
      expect(guard.background, isEmpty);
    }
  });

  test('refuses every other OPTIONS request', () {
    for (final announced in [
      'POST',
      'put',
      'PATCH',
      'DELETE',
      'OPTIONS',
      'GET, POST',
      '',
      null,
    ]) {
      final cdp = FakeCdp();
      final guard = Guard(cdp, cdp.clock)
        ..begin([])
        ..handle(preflight(announced));
      expect(cdp.sent, [no('r1')], reason: '$announced');
      expect(guard.end(), [('OPTIONS', 'https://api.x/v1/me')]);
    }
  });

  test(
    'keeps the write a refused preflight announces, the first one',
    () async {
      const key = ('OPTIONS', 'https://api.x/v1/me');
      guard.handle(preflight('POST'));
      expect(guard.announces, isEmpty); // outside a click: nothing to card
      guard
        ..begin([])
        ..handle(preflight('PUT'))
        ..handle(preflight('DELETE'));
      expect(guard.announces, {key: 'PUT'});
      guard.begin([]);
      await fire(
        'Network.requestWillBeSent',
        willSend('OPTIONS', 'https://api.x/v1/me', 'n9')
          ..['params'] = {
            'requestId': 'n9',
            'request': {
              'method': 'OPTIONS',
              'url': 'https://api.x/v1/me',
              'headers': {'Access-Control-Request-Method': 'PATCH'},
            },
          },
      );
      expect(guard.announces, {key: 'PATCH'});
    },
  );

  test('refuses OPTIONS without headers, and a POST that has the header', () {
    guard
      ..handle(paused('OPTIONS', 'https://api.x/a'))
      ..handle(
        paused(
          'POST',
          'https://api.x/b',
          rid: 'r2',
          headers: {'Access-Control-Request-Method': 'GET'},
        ),
      );
    expect(cdp.methods(), ['Fetch.failRequest', 'Fetch.failRequest']);
    expect(guard.background, [
      ('OPTIONS', 'https://api.x/a'),
      ('POST', 'https://api.x/b'),
    ]);
  });

  test('a request paused twice keeps its first verdict', () {
    // The browser-wide interception pauses again what a tab's own already let
    // through.
    Json at(String path, String rid, [String session = 's1']) => paused(
      'POST',
      'http://x/$path',
      rid: rid,
      session: session,
      network: 'n1',
    );
    guard
      ..begin([api])
      ..handle(at('api', 'f1'))
      ..handle(at('api', 'f2', ''));
    expect(cdp.sent, [go('f1'), go('f2', '')]);
    guard
      ..handle(at('elsewhere', 'f3')) // redirected: judged anew
      ..handle(at('elsewhere', 'f4', ''));
    expect(cdp.methods().skip(2), ['Fetch.failRequest', 'Fetch.failRequest']);
    expect(guard.end(), [('POST', 'http://x/elsewhere')]);
  });

  test('a write is pending from its announcement until it is over', () async {
    Future<void> will(Json m) => fire('Network.requestWillBeSent', m);
    await will(willSend('GET', 'http://x/a', 'g1')); // reads: never waited on
    expect(guard.pending, isEmpty);
    expect(guard.last, 0);
    cdp.now = 2;
    for (final (method, url, network, session) in [
      ('POST', 'http://x/a', 'n1', 's1'),
      ('PUT', 'http://x/b', 'n2', 's1'),
      ('DELETE', 'http://x/c', 'n3', 's1'),
      ('PATCH', 'http://x/d', 'n4', 's2'),
    ]) {
      await will(willSend(method, url, network, session: session));
    }
    expect(guard.pending, hasLength(4));
    expect(guard.last, 2); // an announcement is activity too
    await fire(
      'Fetch.requestPaused',
      paused('POST', 'http://x/a', network: 'n1'),
    );
    await fire('Network.loadingFailed', {
      'params': <String, Object?>{'requestId': 'n2'},
    });
    await fire('Network.loadingFinished', {
      'params': <String, Object?>{'requestId': 'n3'},
    });
    guard.forget('s2'); // its tab closed: no event about it will ever come
    expect(guard.pending, isEmpty);
    // Paused before its announcement arrived (two processes, no order between
    // them): not pending.
    await fire(
      'Fetch.requestPaused',
      paused('POST', 'http://x/e', rid: 'r5', network: 'n5'),
    );
    await will(willSend('POST', 'http://x/e', 'n5'));
    expect(guard.pending, isEmpty);
  });

  test('a write still on its way when the click ends is refused', () async {
    guard.begin([api]);
    await fire(
      'Network.requestWillBeSent',
      willSend('POST', 'http://x/api', 'n1'),
    );
    expect(guard.end(), [api]); // never a success it cannot vouch for
    expect(guard.pending, isEmpty);
    // Arriving late: refused, not granted.
    guard.handle(paused('POST', 'http://x/api', network: 'n1'));
    expect(cdp.sent, [no('r1')]);
  });

  test('journals a granted write once, before it lets it leave', () async {
    final journal = <(Request, int)>[];
    await spent.journaling((r) => journal.add((r, cdp.sent.length)), () async {
      await Future<void>.value(); // the hook outlives a suspension
      guard
        ..begin([api])
        ..handle(paused('POST', 'http://x/api', network: 'n1'))
        // The second layer pauses it again: its first verdict, no second entry.
        ..handle(paused('POST', 'http://x/api', rid: 'r2', network: 'n1'))
        ..handle(paused('GET', 'http://x/a', rid: 'r3'))
        ..handle(paused('POST', 'http://x/other', rid: 'r4'));
    });
    expect(journal, [(api, 0)]); // written before anything was continued
    expect(cdp.methods().take(3), List.filled(3, 'Fetch.continueRequest'));
  });

  test('fails a granted write it could not journal', () {
    for (final failure in <Object>[
      const FormatException('disk full'),
      StateError('broken'),
    ]) {
      final cdp = FakeCdp();
      final guard = Guard(cdp, cdp.clock);
      spent.journaling(
        // ignore: only_throw_errors, both kinds on purpose
        (_) => throw failure,
        () {
          guard.begin([api]);
          expect(
            () => guard.handle(paused('POST', 'http://x/api', network: 'n1')),
            throwsA(isA<Unjournaled>()),
          );
        },
      );
      expect(cdp.sent, [no('r1')], reason: '$failure');
      // The grant is used up: the second layer's pause is refused too.
      guard.handle(paused('POST', 'http://x/api', rid: 'r2', network: 'n1'));
      expect(cdp.sent.last, no('r2'));
    }
  });
}
