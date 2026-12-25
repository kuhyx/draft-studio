/// A server on a free port over a temp data folder, with the fake Claude and
/// Gmail; no test opens a window.
library;

import 'dart:convert';
import 'dart:io';

import 'package:draft_studio_server/src/api.dart';
import 'package:draft_studio_server/src/capture/browser.dart';
import 'package:draft_studio_server/src/capture/service.dart';
import 'package:draft_studio_server/src/claude.dart';
import 'package:draft_studio_server/src/claude_fake.dart';
import 'package:draft_studio_server/src/gmail.dart';
import 'package:draft_studio_server/src/jobs.dart';
import 'package:draft_studio_server/src/loginwin.dart';
import 'package:draft_studio_server/src/server.dart';
import 'package:draft_studio_server/src/store.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'temp.dart';

/// One answer: the status and the body, parsed when it is JSON.
typedef Answer = (int, Object?);

/// The server under test and what it is made of.
final class App {
  /// Wraps the running [server].
  new(this.server, this.store, this.gmail, this.root);

  /// The listening server.
  final Server server;

  /// Its drafts.
  final Store store;

  /// Its Gmail.
  final FakeGmail gmail;

  /// The temp folder holding `data`, `dist` and `locales`.
  final String root;

  final _client = HttpClient();

  /// Where it listens.
  int get port => server.port;

  /// Sends a request and returns the raw response.
  Future<HttpClientResponse> open(
    String method,
    String path, {
    List<int>? bytes,
    Map<String, String> headers = const {},
  }) async {
    final request = await _client.open(method, '127.0.0.1', port, path);
    headers.forEach(
      (key, value) => request.headers.set(key, value, preserveHeaderCase: true),
    );
    if (bytes != null) {
      request
        ..contentLength = bytes.length
        ..add(bytes);
    }
    return await request.close();
  }

  /// Sends [body] as JSON.
  Future<Answer> call(
    String method,
    String path, [
    Object? body,
    Map<String, String> headers = const {},
  ]) async {
    final response = await open(
      method,
      path,
      bytes: body == null ? null : utf8.encode(jsonEncode(body)),
      headers: {
        if (body != null) 'Content-Type': 'application/json',
        ...headers,
      },
    );
    final text = await utf8.decodeStream(response);
    final type = response.headers.value('content-type') ?? '';
    Object? parsed = text;
    if (type.contains('json') || response.statusCode >= 400) {
      try {
        parsed = jsonDecode(text);
      } on FormatException {
        parsed = text;
      }
    }
    return (response.statusCode, parsed);
  }

  /// Ends the server and the client.
  Future<void> close() async {
    _client.close(force: true);
    await server.close(force: true);
  }
}

/// Starts an [App] that is closed when the test ends. Call it in a test or in
/// `setUp`.
Future<App> startApp({
  Claude? claude,
  Gmail? mail,
  Jobs? Function(String data)? jobs,
  Launcher? launcher,
  SpawnWindow? spawn,
}) async {
  ownEnvironment();
  final root = tempDir();
  final dist = p.join(root, 'dist');
  final locales = p.join(root, 'locales');
  void write(String folder, String name, String text) =>
      File(p.join(folder, name))
        ..createSync(recursive: true)
        ..writeAsStringSync(text);
  write(dist, 'index.html', '<html>list __BUILD__</html>');
  write(dist, p.join('d', 'index.html'), '<html>editor</html>');
  write(dist, 'app.js', 'console.log(1)');
  write(dist, 'sw.js', "const BUILD = '__BUILD__'");
  write(locales, 'en.json', '{"dir": "ltr"}');
  write(locales, 'pl.json', '{"dir": "ltr"}');
  write(locales, 'README', 'x');
  final data = p.join(root, 'data');
  final store = Store(data);
  final gmail = FakeGmail(p.join(data, 'gmail-fake.json'));
  final deps = Deps(
    store: store,
    claude: claude ?? FakeClaude(),
    gmail: mail ?? gmail,
    dist: dist,
    locales: locales,
    build: 'abc123',
    jobs: jobs?.call(data),
  );
  final server = await makeServer(
    deps,
    0,
    captures: launcher == null
        ? null
        : CaptureService(store, launcher: launcher),
    spawn:
        spawn ??
        (origin, dataDir, unit) =>
            fail('a test tried to open a real login window'),
  );
  final app = App(server, store, gmail, root);
  addTearDown(app.close);
  return app;
}
