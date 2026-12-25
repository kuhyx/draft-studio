/// One throwaway server unit on its own port, data folder and releases folder:
/// what the deploy tests restart with the real scripts/deploy.sh.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:draft_studio_server/src/clock.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// The repo, from the package root (`dart test` runs there).
final String repo = p.dirname(Directory.current.path);

final String _scratch = p.join(
  Platform.environment['HOME']!,
  'data/claude-scratch/draft-studio',
);

/// A stand-in for chromium: a headed one (the login window) stays open, a
/// headless one (a capture) fails at once.
const fakeChromium =
    '#!/bin/bash\n'
    r'for a in "$@"; do [[ "$a" == --headless* ]] && exit 0; done'
    '\nsleep 12\n';

/// Runs [argv], failing the test unless it exits with 0.
Future<ProcessResult> check(List<String> argv) async {
  final done = await Process.run(argv.first, argv.sublist(1));
  if (done.exitCode != 0) {
    throw StateError('${argv.join(' ')}: ${done.stdout}${done.stderr}');
  }
  return done;
}

/// Compiles the server once for a test file: the program every release copies.
String Function() useProgram() {
  late Directory dir;
  late String program;
  setUpAll(() async {
    dir = Directory.systemTemp.createTempSync('ds-test-exe');
    program = p.join(dir.path, 'draft_studio');
    await check([
      'dart',
      'compile',
      'exe',
      'bin/draft_studio.dart',
      '-o',
      program,
    ]);
  });
  tearDownAll(() => dir.deleteSync(recursive: true));
  return () => program;
}

/// A port nothing listens on.
Future<int> freePort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

/// A non-2xx answer of the instance.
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

/// One throwaway server unit, its data folder and its releases.
class Instance {
  new _(this.program, this.port, this.tag, this.env);

  /// A fresh instance; [program] is the compiled server, [slow] the seconds a
  /// `[slow]` fake call takes, [extra] more variables of the unit.
  static Future<Instance> create(
    String program, {
    String slow = '8',
    Map<String, String> extra = const {},
  }) async {
    final port = await freePort();
    final tag = tokenHex(3);
    final root = p.join(_scratch, 'live-$tag');
    return Instance._(program, port, tag, {
      'DRAFT_STUDIO_DATA': p.join(root, 'data'),
      'DRAFT_STUDIO_CLAUDE': 'fake',
      'DRAFT_STUDIO_GMAIL': 'fake',
      'DRAFT_STUDIO_CHROMIUM': p.join(root, 'chromium'),
      // Never a window on kuhy's screen.
      'DISPLAY': '',
      'WAYLAND_DISPLAY': '',
      'DRAFT_STUDIO_FAKE_SLOW': slow,
      ...extra,
    });
  }

  /// The compiled server.
  final String program;

  /// Its own port.
  final int port;

  /// Names the unit and the folder.
  final String tag;

  /// The variables of the unit.
  final Map<String, String> env;

  /// The unit.
  String get unit => 'ds-test-$tag.service';

  /// Everything of this instance.
  String get root => p.join(_scratch, 'live-$tag');

  /// The drafts and jobs.
  String get data => p.join(root, 'data');

  /// The folder holding the releases and the link `live`.
  String get releases => p.join(root, 'release');

  /// The release folder deploy.sh copies.
  String get source => p.join(root, 'src');

  /// The script the unit runs: which server it is.
  String get _serveScript => p.join(root, 'serve.sh');

  /// Writes a minimal release of [build] into [source].
  Future<void> makeSource(String build) async {
    final dir = Directory(source);
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    Directory(p.join(source, 'web')).createSync(recursive: true);
    await check(['cp', program, p.join(source, 'draft_studio')]);
    await check([
      'cp',
      '-r',
      p.join(repo, 'locales'),
      p.join(source, 'locales'),
    ]);
    File(p.join(source, 'web', 'index.html'))
        .writeAsStringSync('<html>$build __BUILD__</html>');
    File(p.join(source, 'web', 'build-id')).writeAsStringSync('$build\n');
  }

  /// What the unit runs from now on: [command] with the port appended. The
  /// next restart picks it up.
  void serve(String command) {
    File(_serveScript)
        .writeAsStringSync('#!/bin/bash\nexec $command --port $port\n');
  }

  /// Makes `release/live` run from now on.
  void serveRelease() => serve('"${p.join(releases, 'live', 'draft_studio')}"');

  /// The folders and the fake chromium; no unit yet.
  Future<void> prepare({String chromium = fakeChromium}) async {
    Directory(root).createSync(recursive: true);
    final fake = File(p.join(root, 'chromium'))..writeAsStringSync(chromium);
    await check(['chmod', '755', fake.path]);
  }

  /// Starts the unit and waits for [build].
  Future<void> startUnit(String build) async {
    await check([
      'systemd-run',
      '--user',
      '--collect',
      '--quiet',
      '--unit=$unit',
      '--working-directory=$repo',
      '--setenv=PATH=${Platform.environment['PATH']}',
      for (final MapEntry(:key, :value) in env.entries) '--setenv=$key=$value',
      '/bin/bash',
      _serveScript,
    ]);
    await waitFor(build);
  }

  /// A first release `b1`, live, and the unit serving it.
  Future<void> start({String chromium = fakeChromium}) async {
    await prepare(chromium: chromium);
    await makeSource('b1');
    Directory(releases).createSync();
    await check(['cp', '-a', source, p.join(releases, 'build.b1')]);
    await Link(p.join(releases, 'live')).create('build.b1');
    serveRelease();
    await startUnit('b1');
  }

  /// Waits until `/version` says [build].
  Future<void> waitFor(String build) => until(() async {
    try {
      return (await get('/version'))['build'] == build;
    } on IOException {
      return false;
    }
  }, '$unit never served build $build');

  Future<Json> _send(
    String method,
    String path,
    Object? body,
    Duration timeout,
  ) async {
    final client = HttpClient();
    try {
      return await () async {
        final request = await client.open(method, '127.0.0.1', port, path);
        if (body != null) {
          // With a length: like Python's, the server reads no chunked body.
          final bytes = utf8.encode(jsonEncode(body));
          request
            ..headers.contentType = ContentType.json
            ..contentLength = bytes.length
            ..add(bytes);
        }
        final response = await request.close();
        final text = await utf8.decodeStream(response);
        if (response.statusCode >= 300) {
          throw Refused(response.statusCode, text);
        }
        return jsonDecode(text) as Json;
      }().timeout(timeout);
    } finally {
      client.close(force: true);
    }
  }

  /// `GET` [path].
  Future<Json> get(String path) =>
      _send('GET', path, null, const Duration(seconds: 5));

  /// `POST` (or [method]) [body] to [path].
  Future<Json> post(
    String path,
    Object body, {
    String method = 'POST',
    Duration timeout = const Duration(seconds: 5),
  }) => _send(method, path, body, timeout);

  /// Runs the repo's deploy.sh against this instance. [real]: the real build
  /// (scripts/build.sh of `from`), not the prepared release; [shim] goes first
  /// on PATH.
  Future<ProcessResult> deploy(
    String build, {
    String? from,
    bool real = false,
    String? shim,
  }) async {
    final clone = from ?? repo;
    if (!real) await makeSource(build);
    return await Process.run(
      'bash',
      [p.join(clone, 'scripts', 'deploy.sh')],
      environment: {
        'DS_REPO': clone,
        'DS_NO_PULL': '1',
        'DS_UNIT': unit,
        'DS_PORT': '$port',
        'DS_RELEASES': releases,
        'DS_BUILD': build,
        'DS_SRC': real ? '' : source,
        if (shim != null) 'PATH': '$shim:${Platform.environment['PATH']}',
      },
    ).timeout(Duration(seconds: real ? 900 : 55));
  }

  /// Whether the unit [name] runs.
  Future<bool> unitActive(String name) async =>
      (await Process.run('systemctl', [
        '--user',
        'is-active',
        '--quiet',
        name,
      ])).exitCode ==
      0;

  /// The names of this instance's jobs.
  List<String> jobs() {
    final dir = Directory(p.join(data, 'jobs'));
    if (!dir.existsSync()) return [];
    return [for (final e in dir.listSync()) p.basename(e.path)];
  }

  /// Stops the unit, the units it started (and nobody else's) and removes the
  /// folder.
  Future<void> stop() async {
    final record = File(p.join(data, 'login-window.json'));
    final units = [
      for (final job in jobs()) 'ds-call-$job-*',
      if (record.existsSync())
        (jsonDecode(record.readAsStringSync()) as Json)['unit']! as String,
    ];
    for (final name in [unit, ...units]) {
      await Process.run('systemctl', ['--user', 'stop', name]);
    }
    final dir = Directory(root);
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  }
}

/// Polls [done] until it is true, at most [timeout].
Future<void> until(
  FutureOr<bool> Function() done,
  String what, {
  Duration timeout = const Duration(seconds: 30),
}) async {
  final end = monotonic() + timeout.inSeconds;
  while (!await done()) {
    if (monotonic() > end) fail(what);
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

/// A slow fake ask on a fresh draft, returned once the server reports it busy.
/// Also gives the answer of the request the restart will cut.
Future<({String draft, Future<Object> answer})> startAsk(
  Instance instance,
  String text,
) async {
  final draft = (await instance.post('/api/drafts', {'kind': 'text'}))['id']!;
  await instance.post('/api/drafts/$draft', {'text': text}, method: 'PUT');
  final answer = instance
      .post('/api/drafts/$draft/ask', {
        'text': text,
        'from': 0,
        'to': 3,
        'question': '[slow] why',
      }, timeout: const Duration(seconds: 60))
      .then<Object>((v) => v, onError: (Object e) => e);
  await until(
    () async => (await instance.get('/api/busy'))['busy'] == true,
    'the ask never became busy',
  );
  return (draft: draft as String, answer: answer);
}

/// The asks kept on [draft].
Future<List<Object?>> asksOf(Instance instance, String draft) async {
  final meta = (await instance.get('/api/drafts/$draft'))['meta']! as Json;
  return meta['asks']! as List<Object?>;
}

/// The cut ask lands on the draft, exactly once.
Future<void> expectLandsOnce(
  Instance instance,
  String draft,
  Future<Object> answer,
  String text,
) async {
  expect(
    await answer,
    isA<IOException>(),
    reason: "the old server's connection should have been cut",
  );
  await until(
    () async => (await asksOf(instance, draft)).isNotEmpty,
    'the answer never landed',
    timeout: const Duration(seconds: 40),
  );
  final asks = await asksOf(instance, draft);
  expect(
    [for (final a in asks) (a! as Json)['answer']],
    ["[en] About '${text.substring(0, 3)}': [slow] why"],
  );
  await Future<void>.delayed(const Duration(seconds: 1));
  expect(await asksOf(instance, draft), hasLength(1));
}
