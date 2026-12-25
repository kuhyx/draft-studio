/// The program itself, as systemd and the server start it.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/temp.dart';

Map<String, String> _env() => {
  'DRAFT_STUDIO_DATA': p.join(tempDir(), 'data'),
  'DRAFT_STUDIO_CLAUDE': 'fake',
  'DRAFT_STUDIO_GMAIL': 'fake',
  'DRAFT_STUDIO_JOBS': 'inline',
};

Future<Process> _start(List<String> argv) async {
  final process = await Process.start(Platform.resolvedExecutable, [
    'bin/draft_studio.dart',
    ...argv,
  ], environment: _env());
  addTearDown(() => process.kill(ProcessSignal.sigkill));
  return process;
}

Future<int> _freePort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

void main() {
  test('SIGTERM ends the server with an event stream still open', () async {
    final port = await _freePort();
    final server = await _start(['--port', '$port']);
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final url = Uri.parse('http://127.0.0.1:$port/api/events');
    HttpClientResponse? events;
    while (events == null) {
      try {
        events = await (await client.getUrl(url)).close();
      } on SocketException {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
    expect(events.statusCode, 200);
    // The stream breaks off when the server goes.
    events.listen((_) {}, onError: (Object _) {});
    server.kill();
    expect(await server.exitCode.timeout(const Duration(seconds: 30)), 0);
  });

  test('callrun answers one call and ends', () async {
    final dir = tempDir();
    File(p.join(dir, 'call.json')).writeAsStringSync(
      jsonEncode({
        'method': 'intake',
        'ctx': {
          'kind': 'mail',
          'lang': 'pl',
          'brief': 'kot',
          'intake': <Object?>[],
          'text': '',
        },
      }),
    );
    final run = await _start(['callrun', dir]);
    expect(await run.exitCode, 0);
    final result =
        jsonDecode(File(p.join(dir, 'result.json')).readAsStringSync()) as Map;
    expect(result['ok'], isTrue, reason: '$result');
    expect(File(p.join(dir, 'pid')).existsSync(), isTrue);
  });

  test('capture login refuses what is no web address', () async {
    final run = await _start(['capture', 'login', 'not-a-url']);
    final errors = utf8.decodeStream(run.stderr);
    expect(await run.exitCode, 2);
    expect(await errors, contains('not an http(s) URL'));
  });
}
