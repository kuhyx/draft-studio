// The journal hook over a real loopback WebSocket: the guard runs in the zone
// of the call that reads the event, so a decision's run journals every granted
// write, though socket, session and guard were all made outside that run.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:draft_studio_server/src/capture/cdp.dart';
import 'package:draft_studio_server/src/capture/errors.dart';
import 'package:draft_studio_server/src/capture/guard.dart';
import 'package:draft_studio_server/src/capture/spent.dart' as spent;
import 'package:draft_studio_server/src/capture/volatile.dart';
import 'package:draft_studio_server/src/clock.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:test/test.dart';

import '../support/capture_fakes.dart';

const Request api = ('POST', 'http://x/api');

/// A browser that pauses one POST while the client's call is waiting, and
/// answers the call only after the verdict on it came.
class Browser {
  new _(this._server) {
    _server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      int? call;
      socket.listen((data) {
        final message = jsonDecode(data as String) as Json;
        final method = message['method']! as String;
        heard.add(method);
        if (!method.startsWith('Fetch.')) {
          call = message['id']! as int;
          socket.add(
            jsonEncode({
              ...paused(api.$1, api.$2),
              'method': 'Fetch.requestPaused',
            }),
          );
          return;
        }
        if (!verdict.isCompleted) verdict.complete(method);
        socket.add(jsonEncode({'id': call, 'result': <String, Object?>{}}));
      });
    });
  }

  static Future<Browser> start() async =>
      Browser._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;
  final List<String> heard = [];
  final Completer<String> verdict = Completer<String>();

  String get url => 'ws://127.0.0.1:${_server.port}/devtools';

  Future<void> close() => _server.close(force: true);
}

void main() {
  late Browser browser;
  late Cdp cdp;
  late Guard guard;

  setUp(() async {
    browser = await Browser.start();
    final wire = await connect(browser.url, const Duration(seconds: 5));
    cdp = Cdp(wire, deadline: monotonic() + 10);
    guard = Guard(cdp, monotonic)..begin([api]);
  });

  tearDown(() async {
    cdp.close();
    await browser.close();
  });

  test('a granted write is journaled, then continued', () async {
    final journal = <Request>[];
    await spent.journaling(journal.add, () => cdp.call('Runtime.evaluate'));
    expect(await browser.verdict.future, 'Fetch.continueRequest');
    expect(journal, [api]);
    expect(guard.end(), isEmpty);
  });

  test('a journal that throws fails the write, which never leaves', () async {
    await expectLater(
      spent.journaling(
        (_) => throw const FileSystemException('disk full'),
        () => cdp.call('Runtime.evaluate'),
      ),
      throwsA(isA<Unjournaled>()),
    );
    expect(await browser.verdict.future, 'Fetch.failRequest');
    expect(browser.heard, isNot(contains('Fetch.continueRequest')));
    expect(guard.verdicts, isEmpty);
  });
}
