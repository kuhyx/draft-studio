// The CDP session: inline event dispatch, one deadline, named failures.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:draft_studio_server/src/capture/cdp.dart';
import 'package:draft_studio_server/src/capture/errors.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:test/test.dart';

/// Answers each sent call with what [script] returns: messages, raw strings, or
/// errors to throw.
class ScriptWire implements Wire {
  new([List<Object> Function(Json)? script])
    : script =
          script ??
          ((m) => [
            {
              'id': m['id'],
              'result': {'ok': m['method']},
            },
          ]);

  final List<Object> Function(Json) script;
  final List<Object> inbox = [];
  final List<Json> sent = [];
  bool closed = false;
  bool broken = false;
  void Function(Duration)? silent;

  @override
  void send(String text) {
    if (broken) throw const WsClosed('broken pipe');
    final message = jsonDecode(text) as Json;
    sent.add(message);
    inbox.addAll(script(message));
  }

  @override
  Future<String?> next(Duration wait) async {
    if (inbox.isEmpty) {
      silent?.call(wait);
      return null;
    }
    final item = inbox.removeAt(0);
    if (item is Exception) throw item;
    return item is String ? item : jsonEncode(item);
  }

  @override
  void close() => closed = true;
}

double Function() ticking() {
  var now = 0.0;
  return () => now += 0.01;
}

Cdp session(Wire wire, {double deadline = 10}) =>
    Cdp(wire, deadline: deadline, clock: ticking());

void main() {
  test('call dispatches events while waiting, skips other answers', () async {
    final seen = <Object?>[];
    final wire = ScriptWire(
      (m) => [
        {'method': 'Fetch.requestPaused', 'params': <String, Object?>{}},
        {'method': 'Network.dataReceived', 'params': <String, Object?>{}},
        {
          'id': 999,
          'error': {'message': 'stale'},
        },
        {'id': 998, 'result': <String, Object?>{}},
        {
          'id': m['id'],
          'result': {'frameId': 'f'},
        },
      ],
    );
    final cdp = session(wire)
      ..on('Fetch.requestPaused', (m) => seen.add(m['method']));
    expect(
      await cdp.call('Page.navigate', session: 's1', params: {'url': 'u'}),
      {'frameId': 'f'},
    );
    expect(wire.sent, [
      {
        'id': 1,
        'method': 'Page.navigate',
        'params': {'url': 'u'},
        'sessionId': 's1',
      },
    ]);
    expect(seen, ['Fetch.requestPaused']);
    cdp.close();
    expect(wire.closed, isTrue);
  });

  test('a handler may call while an outer call waits', () async {
    final wire = ScriptWire(
      (m) => [
        if (m['method'] == 'Outer') {'method': 'Event'},
        {
          'id': m['id'],
          'result': {'of': m['method']},
        },
      ],
    );
    final cdp = session(wire);
    Json? inner;
    cdp.on('Event', (_) async => inner = await cdp.call('Inner'));
    expect(await cdp.call('Outer'), {'of': 'Outer'});
    expect(inner, {'of': 'Inner'});
  });

  test('error answers are ChromiumFailed, a bare answer is empty', () async {
    final wire = ScriptWire(
      (m) => [
        {
          'id': m['id'],
          'error': {'message': 'No target'},
        },
      ],
    );
    await expectLater(
      session(wire).call('Target.attachToTarget'),
      throwsA(
        isA<ChromiumFailed>().having(
          (e) => e.extra['detail'],
          'detail',
          contains('No target'),
        ),
      ),
    );
    final bare = ScriptWire(
      (m) => [
        <String, Object?>{'id': m['id']},
      ],
    );
    expect(await session(bare).call('Page.enable'), isEmpty);
  });

  test('pump runs until its time is up', () async {
    final wire = ScriptWire()..inbox.add({'method': 'Page.loadEventFired'});
    var loads = 0;
    final cdp = session(wire)..on('Page.loadEventFired', (_) => loads++);
    await cdp.pump(const Duration(milliseconds: 100));
    expect(loads, 1);
  });

  test('deadline and transport failures', () async {
    await expectLater(
      session(ScriptWire((_) => []), deadline: 0.05).call('Runtime.evaluate'),
      throwsA(isA<CaptureTimeout>()),
    );
    for (final (failure, matcher) in <(Object, Matcher)>[
      (TimeoutException('slow'), isA<CaptureTimeout>()),
      (const WsClosed('eof'), isA<ChromiumFailed>()),
      ('{not json', isA<ChromiumFailed>()),
      ('[1]', isA<ChromiumFailed>()),
    ]) {
      await expectLater(
        session(ScriptWire((_) => [failure])).call('Runtime.evaluate'),
        throwsA(matcher),
        reason: '$failure',
      );
    }
  });

  test('a send failure is named', () {
    final wire = ScriptWire()..broken = true;
    expect(
      () => session(wire).send('Browser.close'),
      throwsA(
        isA<ChromiumFailed>().having(
          (e) => e.extra['detail'],
          'detail',
          contains('send Browser.close'),
        ),
      ),
    );
  });

  test('drain answers until the hang up, even past the deadline', () async {
    final wire = ScriptWire()
      ..inbox.addAll([
        {
          'method': 'Fetch.requestPaused',
          'params': {'requestId': 'late'},
        },
        const WsClosed('eof'),
      ]);
    final seen = <Object?>[];
    // The capture already timed out.
    final cdp = Cdp(wire, deadline: 10, clock: () => 100)
      ..on(
        'Fetch.requestPaused',
        (m) => seen.add((m['params']! as Json)['requestId']),
      );
    await cdp.drain(const Duration(seconds: 5));
    expect(seen, ['late']);
    expect(cdp.deadline, 105);
  });

  test('drain gives up after its time', () async {
    var now = 0.0;
    final wire = ScriptWire()
      ..silent = (wait) => now += wait.inMicroseconds / 1e6;
    final cdp = Cdp(wire, deadline: 1, clock: () => now);
    await cdp.drain(const Duration(seconds: 2));
    expect(now, greaterThanOrEqualTo(2));
  });

  group('wire, over a loopback server', () {
    late HttpServer server;
    late Completer<WebSocket> peer;
    String url() => 'ws://127.0.0.1:${server.port}/devtools';

    setUp(() async {
      peer = Completer<WebSocket>();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0)
        ..listen((request) async {
          if (request.uri.path != '/devtools') {
            await request.response.close();
            return;
          }
          expect(request.headers['origin'], isNull);
          peer.complete(await WebSocketTransformer.upgrade(request));
        });
    });
    tearDown(() => server.close(force: true));

    test('reads text and bytes, sends, and ends', () async {
      const second = Duration(seconds: 5);
      final wire = await connect(url(), second);
      final other = await peer.future;
      final got = other.first;
      wire.send('hello');
      expect(await got, 'hello');
      expect(await wire.next(const Duration(milliseconds: 10)), isNull);
      other
        ..add('one')
        ..add(utf8.encode('two'));
      expect(await wire.next(second), 'one');
      expect(await wire.next(second), 'two');
      wire.close();
      await expectLater(wire.next(second), throwsA(isA<WsClosed>()));
      expect(() => wire.send('x'), throwsA(isA<WsClosed>()));
    });

    test('a peer that hangs up or sends bad bytes ends the wire', () async {
      const second = Duration(seconds: 5);
      final wire = await connect(url(), second);
      final other = await peer.future;
      // A binary frame that is no UTF-8, then the hang up.
      other.add([0xff, 0xfe]);
      await expectLater(wire.next(second), throwsA(isA<WsClosed>()));
      await other.close();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      wire.close();
    });

    test('a refused handshake is WsClosed', () async {
      await expectLater(
        connect('ws://127.0.0.1:${server.port}/no', const Duration(seconds: 5)),
        throwsA(
          isA<WsClosed>().having((e) => '$e', 'text', contains('handshake')),
        ),
      );
    });
  });
}
