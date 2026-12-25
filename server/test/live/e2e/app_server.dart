/// The server under test as a process the tests can stop and start again
/// (same port, same data), with the fake Claude and the fake Gmail.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:draft_studio_server/src/capture/browser.dart' show chromiumPath;
import 'package:draft_studio_server/src/group.dart';
import 'package:path/path.dart' as p;

import 'build.dart';

/// A port nothing listens on.
Future<int> freePort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

/// A non-2xx answer of the server.
class Refused implements Exception {
  /// Status and body.
  new(this.status, this.body);

  /// The HTTP status.
  final int status;

  /// What came with it.
  final String body;

  @override
  String toString() => 'HTTP $status: $body';
}

/// One server over one temp folder.
final class AppServer {
  new _(this.program, this.dist, this.port, this.root, this.environment);

  /// A server the test runs itself (in process, with fakes) on [port], over
  /// [root]; only the calls and [close] are for it.
  static AppServer attach(int port, String root) =>
      AppServer._('', '', port, root, {});

  /// Builds what is needed and makes the folder; [extra] adds variables, e.g.
  /// `{'DRAFT_STUDIO_JOBS': 'files'}`. Call [start] next.
  static Future<AppServer> create({
    Map<String, String> extra = const {},
  }) async {
    final dist = await buildPage();
    final program = await buildServer();
    final root = scratchDir('ds-e2e-').path;
    final locales = Directory(p.join(root, 'locales'))..createSync();
    for (final file in Directory(p.join(repo, 'locales')).listSync()) {
      if (file is File) {
        file.copySync(p.join(locales.path, p.basename(file.path)));
      }
    }
    return AppServer._(program, dist, await freePort(), root, {
      'DRAFT_STUDIO_DATA': p.join(root, 'data'),
      'DRAFT_STUDIO_LOCALES': locales.path,
      'DRAFT_STUDIO_CLAUDE': 'fake',
      // No systemd units; the restart under load is test/live/deploy.
      'DRAFT_STUDIO_JOBS': 'inline',
      'DRAFT_STUDIO_GMAIL': 'fake',
      'DRAFT_STUDIO_CHROMIUM': chromiumPath(),
      ...extra,
    });
  }

  /// The compiled server.
  final String program;

  /// The built page it serves.
  final String dist;

  /// Where it listens, kept over restarts.
  final int port;

  /// The temp folder with `data` and `locales`.
  final String root;

  /// Its variables; a change applies at the next [start].
  final Map<String, String> environment;

  Process? _process;
  final _client = HttpClient()..findProxy = (_) => 'DIRECT';

  /// What it wrote to stderr, for a failing test.
  final StringBuffer output = StringBuffer();

  /// `http://127.0.0.1:<port>`.
  String get base => 'http://127.0.0.1:$port';

  /// Its drafts and settings.
  String get data => p.join(root, 'data');

  /// The locale files it serves; a test may add one.
  String get locales => p.join(root, 'locales');

  /// Starts it and waits for `/version`.
  Future<void> start({String build = 'e2e'}) async {
    final process = _process = await startGroup(
      [
        program,
        '--port',
        '$port',
        '--build',
        build,
        '--dist',
        dist,
        '--locales',
        locales,
      ],
      env: {...Platform.environment, ...environment},
    );
    unawaited(process.stdout.drain<void>());
    process.stderr.transform(utf8.decoder).listen(output.write);
    for (var i = 0; i < 100; i++) {
      try {
        await get('/version');
        return;
      } on SocketException {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      } on HttpException {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
    throw StateError('server did not come up: $output');
  }

  /// Signals the whole group (SIGTERM is what a deploy sends) and waits.
  Future<void> stop([ProcessSignal signal = ProcessSignal.sigkill]) async {
    final process = _process;
    if (process == null) return;
    _process = null;
    Process.killPid(-process.pid, signal);
    await process.exitCode.timeout(
      const Duration(seconds: 20),
      onTimeout: () {
        killGroup(process);
        return process.exitCode;
      },
    );
  }

  /// Stops it and deletes the folder.
  Future<void> close() async {
    await stop();
    _client.close(force: true);
    final dir = Directory(root);
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  }

  Future<Object?> _send(String method, String path, [Object? body]) async {
    final request = await _client.openUrl(method, Uri.parse('$base$path'));
    request.persistentConnection = false;
    if (body != null) {
      final bytes = utf8.encode(jsonEncode(body));
      request.headers.contentType = ContentType.json;
      request
        ..contentLength = bytes.length
        ..add(bytes);
    }
    final response = await request.close();
    final text = await utf8.decodeStream(response);
    if (response.statusCode >= 300) throw Refused(response.statusCode, text);
    final type = response.headers.contentType?.mimeType ?? '';
    return type.contains('json') ? jsonDecode(text) : text;
  }

  /// Posts the bytes of a picture; the JSON answered.
  Future<Object?> upload(String path, List<int> bytes) async {
    final request = await _client.postUrl(Uri.parse('$base$path'));
    request.persistentConnection = false;
    request.headers.contentType = ContentType('image', 'png');
    request
      ..contentLength = bytes.length
      ..add(bytes);
    final response = await request.close();
    final text = await utf8.decodeStream(response);
    if (response.statusCode >= 300) throw Refused(response.statusCode, text);
    return jsonDecode(text);
  }

  /// `GET`, the JSON decoded.
  Future<Object?> get(String path) => _send('GET', path);

  /// `POST` (or [method]) with a JSON body.
  Future<Object?> post(String path, Object body, {String method = 'POST'}) =>
      _send(method, path, body);
}
