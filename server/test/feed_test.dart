import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:draft_studio_server/src/feed.dart';
import 'package:test/test.dart';

/// Serves one event stream of [feed]; the lines a client reads from it.
Future<(HttpClient, Stream<String>, Completer<void>)> _open(
  Feed feed, {
  Duration every = heartbeat,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  final ended = Completer<void>();
  server.listen((request) async {
    await stream(request.response, feed, every: every);
    ended.complete();
  });
  final client = HttpClient();
  addTearDown(() => client.close(force: true));
  final request = await client.getUrl(
    Uri.parse('http://127.0.0.1:${server.port}/api/events'),
  );
  final response = await request.close();
  expect(response.headers.value('content-type'), 'text/event-stream');
  final lines = response
      .transform(utf8.decoder)
      .transform(const LineSplitter());
  return (client, lines, ended);
}

void main() {
  test('a bump reaches every listener from then on', () {
    final feed = Feed()..bump('before');
    final seen = <String>[];
    feed.changes.listen(seen.add);
    feed.bump('cccccc');
    expect(seen, ['cccccc']);
  });

  test('the stream pushes draft ids, one per burst and draft', () async {
    final feed = Feed();
    final (_, lines, _) = await _open(feed);
    final read = StreamIterator(lines);
    Future<String> next() async {
      expect(await read.moveNext(), isTrue);
      return read.current;
    }

    expect(
      [await next(), await next(), await next()],
      ['retry: 1000', ': open', ''],
    );
    feed
      ..bump('aaaaaa')
      ..bump('aaaaaa')
      ..bump('bbbbbb');
    expect(
      [await next(), await next(), await next(), await next()],
      ['data: {"id": "aaaaaa"}', '', 'data: {"id": "bbbbbb"}', ''],
    );
    await read.cancel();
  });

  test('the stream beats and ends when the client leaves', () async {
    final feed = Feed();
    final (client, lines, ended) = await _open(
      feed,
      every: const Duration(milliseconds: 10),
    );
    expect(await lines.firstWhere((line) => line == ': hb'), ': hb');
    client.close(force: true);
    await ended.future.timeout(const Duration(seconds: 5));
  });
}
