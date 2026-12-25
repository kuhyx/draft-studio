/// What a hand-written request may not do: a second foreign `Host` or `Origin`,
/// dot segments, a proposal number too long for an int, a failed disk write.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:draft_studio_server/src/headguard.dart';
import 'package:draft_studio_server/src/log.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/app.dart';

Future<String> _raw(App app, String request) async {
  final socket = await Socket.connect('127.0.0.1', app.port);
  socket.write(request);
  final answer = await utf8.decodeStream(socket);
  socket.destroy();
  return answer;
}

String _status(String answer) => answer.split('\r\n').first;

Future<String> _make(App app) async {
  final (_, body) = await app.call('POST', '/api/drafts', {'kind': 'text'});
  return (body! as Map<String, Object?>)['id']! as String;
}

String _scan(HeadScanner scanner, String text, {int step = 1 << 20}) {
  final bytes = latin1.encode(text);
  final out = BytesBuilder();
  for (var i = 0; i < bytes.length; i += step) {
    out.add(scanner.add(bytes.skip(i).take(step).toList()));
  }
  return latin1.decode(out.takeBytes());
}

void main() {
  late App app;

  setUp(() async => app = await startApp());

  String get(String path, List<String> headers, [String method = 'GET']) =>
      '$method $path HTTP/1.1\r\n${headers.map((h) => '$h\r\n').join()}'
      'Connection: close\r\n\r\n';

  test('the first and the last Host and Origin must be our own', () async {
    final good = 'Host: 127.0.0.1:${app.port}';
    final also = 'Host: localhost:${app.port}';
    const bad = 'Host: evil.com';
    final mine = 'Origin: http://127.0.0.1:${app.port}';
    const theirs = 'Origin: http://evil.com';
    for (final headers in [
      [bad, good],
      [good, bad],
      ['HOST: evil.com', good],
      [good, bad, good],
      // Python would take the first; two that disagree are no browser.
      [good, also],
      [good, mine, theirs],
      [good, theirs, mine],
    ]) {
      final answer = await _raw(app, get('/version', headers));
      expect(_status(answer), 'HTTP/1.1 403 Forbidden', reason: '$headers');
    }
    for (final headers in [
      [good],
      [good, good],
      [also, mine, mine],
    ]) {
      final answer = await _raw(app, get('/version', headers));
      expect(_status(answer), 'HTTP/1.1 200 OK', reason: '$headers');
    }
  });

  test('a later request of one connection is checked too', () async {
    final host = 'Host: 127.0.0.1:${app.port}';
    const chunks = 'Transfer-Encoding: chunked';
    final head = 'POST /api/captures/none/deny HTTP/1.1\r\n$host\r\n';
    for (final first in [
      '${head}Content-Length: 2\r\n\r\n{}',
      '$head$chunks\r\n\r\n2;x=y\r\n{}\r\n0\r\n\r\n',
    ]) {
      final answer = await _raw(
        app,
        '$first${get('/version', ['Host: evil.com', host])}',
      );
      expect(answer, contains('403 Forbidden'), reason: first);
    }
  });

  test('a head cut off by the client is not waited for', () async {
    final socket = await Socket.connect('127.0.0.1', app.port);
    socket.write('GET /version HTTP/1.1\r\nHos');
    await socket.close();
    expect(await utf8.decodeStream(socket), isNot(contains('200 OK')));
    socket.destroy();
  });

  test('dot segments reach the routes as they were sent', () async {
    final host = ['Host: 127.0.0.1:${app.port}'];
    final kept = await _make(app);
    final other = await _make(app);
    for (final dots in ['%2e%2e', '%2E.', '..', '.']) {
      final answer = await _raw(
        app,
        get('/api/drafts/$other/$dots/$kept', host, 'DELETE'),
      );
      expect(_status(answer), 'HTTP/1.1 404 Not Found', reason: dots);
    }
    expect((await app.call('GET', '/api/drafts/$kept')).$1, 200);
    for (final path in [
      '/%2e%2e/secret',
      '/../data/drafts/$kept/meta.json',
      '/api/drafts/$kept/assets/..?x=/../y',
    ]) {
      final answer = await _raw(app, get(path, host));
      expect(_status(answer), 'HTTP/1.1 404 Not Found', reason: path);
    }
  });

  test('leading slashes count as one, as in Python', () async {
    for (final path in ['//api/drafts', '///api/drafts']) {
      final answer = await _raw(
        app,
        get(path, ['Host: 127.0.0.1:${app.port}']),
      );
      expect(_status(answer), 'HTTP/1.1 200 OK', reason: path);
    }
  });

  test('a proposal number too long for an int is not found', () async {
    final id = await _make(app);
    final short = await app.call(
      'POST',
      '/api/drafts/$id/proposals/7/reject',
      <String, Object?>{},
    );
    final long = await app.call(
      'POST',
      '/api/drafts/$id/proposals/99999999999999999999/reject',
      <String, Object?>{},
    );
    expect(long.$1, 404);
    expect(long.$2, short.$2);
    expect(short.$1, 404);
  });

  test('a failed disk write ends the request and is logged', () async {
    // A file where the drafts folder belongs.
    final drafts = Directory(p.join(app.root, 'data', 'drafts'));
    if (drafts.existsSync()) drafts.deleteSync(recursive: true);
    File(p.join(app.root, 'data', 'drafts'))
      ..createSync(recursive: true)
      ..writeAsStringSync('');
    final logged = <LogRecord>[];
    final listening = log.onRecord.listen(logged.add);
    addTearDown(listening.cancel);
    const body = '{"kind": "text"}';
    final answer = await _raw(
      app,
      'POST /api/drafts HTTP/1.1\r\nHost: 127.0.0.1:${app.port}\r\n'
      'Content-Length: ${body.length}\r\n\r\n$body',
    ).timeout(const Duration(seconds: 5));
    // As Python: no answer, the connection ends.
    expect(answer, isEmpty);
    expect(
      logged.where((r) => r.level == Level.SEVERE).single.error,
      isA<FileSystemException>(),
    );
  });

  group('the scanner', () {
    test('takes its input in any pieces', () {
      const text =
          'POST /a/%2e%2e?q=.. HTTP/1.1\r\nHost: a\r\nContent-Length: 3\r\n'
          '\r\nx..GET /. HTTP/1.1\nHost: a\nHost: b\r\n\n';
      final whole = _scan(HeadScanner(), text);
      expect(whole, contains('POST /a/%252E%252E?q=.. HTTP/1.1'));
      expect(whole, contains('x..GET /%252E HTTP/1.1'));
      expect(whole, contains('Host: *'));
      expect(_scan(HeadScanner(), text, step: 1), whole);
    });

    test('passes on what it cannot follow', () {
      const chunked = 'POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n';
      const rest = 'zz\r\nGET /.. HTTP/1.1\r\n\r\n';
      expect(_scan(HeadScanner(), '$chunked$rest'), '$chunked$rest');
      final long = 'GET /.. ${'a' * maxHead}b';
      expect(_scan(HeadScanner(), long), long);
      final odd = HeadScanner();
      expect(_scan(odd, 'junk\r\n\r\n'), 'junk\r\n\r\n');
      expect(_scan(odd, 'GET'), '');
      expect(latin1.decode(odd.flush()), 'GET');
    });

    test('a long chunk line is not kept whole', () {
      final text =
          'POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n'
          '1;${'a' * (maxHead + 5)}\r\nx\r\n0\r\n\r\nGET /. HTTP/1.1\r\n\r\n';
      expect(_scan(HeadScanner(), text), contains('GET /%252E '));
    });
  });

  test('the guarded server socket is a plain one outside', () async {
    final inner = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final guarded = GuardedServerSocket(inner);
    expect(guarded.port, inner.port);
    expect(guarded.address, inner.address);
    final accepted = guarded.first;
    final client = await Socket.connect('127.0.0.1', inner.port);
    final socket = await accepted
      ..encoding = utf8;
    expect(socket.encoding, utf8);
    expect(socket.port, inner.port);
    expect(socket.remotePort, client.port);
    expect(socket.address.address, '127.0.0.1');
    expect(socket.remoteAddress.address, '127.0.0.1');
    expect(socket.setOption(SocketOption.tcpNoDelay, true), isTrue);
    socket.setRawOption(
      RawSocketOption.fromBool(
        RawSocketOption.levelSocket,
        // SO_KEEPALIVE on Linux.
        9,
        true,
      ),
    );
    expect(
      socket.getRawOption(
        RawSocketOption(RawSocketOption.levelSocket, 9, Uint8List(4)),
      ),
      isNotEmpty,
    );
    socket
      ..write('a')
      ..writeAll(['b', 'c'])
      ..writeln('d')
      ..writeCharCode(101)
      ..add([102]);
    await socket.addStream(Stream.value([103]));
    await socket.flush();
    await socket.close();
    expect(await utf8.decodeStream(client), 'abcd\nefg');
    client.destroy();
    expect(() => socket.addError(StateError('x')), throwsUnsupportedError);
    socket.destroy();
    await socket.done.catchError((Object _) => null);
    await guarded.close();
  });
}
