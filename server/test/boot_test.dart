/// The environment becomes a server; a stop drains jobs that are writing.
library;

import 'dart:async';
import 'dart:io';

import 'package:draft_studio_server/src/boot.dart';
import 'package:draft_studio_server/src/claude_fake.dart';
import 'package:draft_studio_server/src/durable.dart';
import 'package:draft_studio_server/src/env.dart';
import 'package:draft_studio_server/src/log.dart';
import 'package:draft_studio_server/src/server.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/temp.dart';

Future<int> _freePort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

// Asks until the server is up.
Future<String> _version(int port) async {
  final client = HttpClient();
  try {
    for (var i = 0; ; i++) {
      try {
        final request = await client.get('127.0.0.1', port, '/version');
        final response = await request.close();
        return String.fromCharCodes(
          await response.expand((bytes) => bytes).toList(),
        );
      } on SocketException {
        if (i > 500) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }
  } finally {
    client.close(force: true);
  }
}

List<LogRecord> _logged() {
  final records = <LogRecord>[];
  final listening = log.onRecord.listen(records.add);
  addTearDown(listening.cancel);
  return records;
}

void main() {
  late String home;

  setUp(() {
    ownEnvironment();
    home = tempDir();
    environment
      ..['DRAFT_STUDIO_CLAUDE'] = 'fake'
      ..['DRAFT_STUDIO_GMAIL'] = 'fake'
      ..remove('DRAFT_STUDIO_JOBS')
      ..remove('DRAFT_STUDIO_LOCALES');
  });

  test('the flags and their defaults', () {
    expect(parseArgs([], '/h'), (
      port: defaultPort,
      build: '',
      dist: '/h/web',
      locales: '/h/locales',
    ));
    expect(
      parseArgs([
        '--port',
        '9999',
        '--build=zz',
        '--dist',
        '/d',
        '--locales=/l',
      ], '/h'),
      (port: 9999, build: 'zz', dist: '/d', locales: '/l'),
    );
    environment['DRAFT_STUDIO_LOCALES'] = '/env';
    expect(parseArgs([], '/h').locales, '/env');
    for (final bad in [
      ['--port'],
      ['--port', 'x'],
      ['--nope'],
    ]) {
      expect(() => parseArgs(bad, '/h'), throwsFormatException);
    }
  });

  test('by default Claude runs in units of its own, with job files', () {
    final deps = makeDeps(parseArgs(['--build', 'zz'], home));
    expect(deps.claude, isA<DurableClaude>());
    expect(deps.jobs, isNotNull);
    expect(deps.build, 'zz');
  });

  test('inline mode has no jobs, files mode keeps them in process', () {
    environment['DRAFT_STUDIO_JOBS'] = 'inline';
    var deps = makeDeps(parseArgs([], home));
    expect(deps.jobs, isNull);
    expect(deps.claude, isA<FakeClaude>());
    environment['DRAFT_STUDIO_JOBS'] = 'files';
    deps = makeDeps(parseArgs([], home));
    expect(deps.jobs, isNotNull);
    expect(deps.claude, isA<FakeClaude>());
  });

  test('the build id is read from the built page', () {
    final options = parseArgs(['--dist', home], home);
    expect(makeDeps(options).build, 'dev');
    File(p.join(home, 'build-id')).writeAsStringSync(' abc \n');
    expect(makeDeps(options).build, 'abc');
  });

  test('a stop ends the listening', () async {
    final port = await _freePort();
    final stop = StreamController<void>();
    final running = run(
      ['--port', '$port', '--build', 'zz'],
      home: home,
      stop: stop.stream,
    );
    expect(await _version(port), '{"build": "zz"}');
    stop.add(null);
    await running;
    await expectLater(
      Socket.connect('127.0.0.1', port),
      throwsA(isA<SocketException>()),
    );
    await stop.close();
  });

  test('a stop ends a server without jobs too', () async {
    environment['DRAFT_STUDIO_JOBS'] = 'inline';
    final port = await _freePort();
    final stop = StreamController<void>();
    final running = run(['--port', '$port'], home: home, stop: stop.stream);
    await _version(port);
    stop.add(null);
    await running;
    await stop.close();
  });

  test('without a stop of its own the server ends on SIGTERM', () async {
    final term = StreamController<Object?>();
    final watch = sigterm;
    sigterm = () => term.stream;
    addTearDown(() => sigterm = watch);
    final port = await _freePort();
    final running = run(['--port', '$port']);
    await _version(port);
    term.add(null);
    await running;
    await term.close();
  });

  test('a port in use reaches the caller', () async {
    final taken = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(taken.close);
    await expectLater(
      run(['--port', '${taken.port}'], home: home),
      throwsA(isA<SocketException>()),
    );
  });

  test('an error nobody waits for is logged and no more', () async {
    final logged = _logged();
    await guarded(() async {
      unawaited(Future<void>.error(StateError('adrift')));
      await Future<void>.delayed(Duration.zero);
    });
    expect(logged.single.level, Level.SEVERE);
    expect(logged.single.error, isA<StateError>());
  });

  test('a log line goes to stderr, with its error and stack', () {
    final printed = StringBuffer();
    IOOverrides.runZoned(() {
      printRecord(LogRecord(Level.INFO, 'up', 'draft_studio'));
      printRecord(
        LogRecord(
          Level.SEVERE,
          'down',
          'draft_studio',
          'why',
          StackTrace.fromString('where'),
        ),
      );
    }, stderr: () => _Sink(printed));
    expect(
      printed.toString(),
      'INFO draft_studio: up\nERROR draft_studio: down\nwhy\nwhere\n',
    );
  });
}

final class _Sink implements Stdout {
  new(this.buffer);

  final StringBuffer buffer;

  @override
  void writeln([Object? object = '']) => buffer.writeln(object);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
