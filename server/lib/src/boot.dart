/// Builds the server from the environment, takes up the last server's work and
/// serves.
///
/// A stop (SIGTERM from systemd on a restart or deploy) ends the listening,
/// lets any job that is writing its answer finish, and returns. Work that
/// waits on Claude needs no wait: it runs in its own unit and the next server
/// replays the job (`durable.dart`).
library;

import 'dart:async';
import 'dart:io';

import 'package:draft_studio_server/src/api.dart';
import 'package:draft_studio_server/src/claude_fake.dart';
import 'package:draft_studio_server/src/detach.dart';
import 'package:draft_studio_server/src/durable.dart';
import 'package:draft_studio_server/src/env.dart';
import 'package:draft_studio_server/src/gmail.dart';
import 'package:draft_studio_server/src/jobs.dart';
import 'package:draft_studio_server/src/log.dart';
import 'package:draft_studio_server/src/server.dart';
import 'package:draft_studio_server/src/store.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

/// The longest a stop waits for answers being written.
const drain = Duration(seconds: 15);

/// What stops a server that was given no stop of its own. A test sets it: a
/// real SIGTERM would end the whole test run.
Stream<Object?> Function() sigterm = ProcessSignal.sigterm.watch;

/// The command line of the server.
typedef Options = ({int port, String build, String dist, String locales});

/// Reads `--port`, `--build`, `--dist` and `--locales`; the folders default to
/// `web/` and `locales/` in [home], the folder of the executable.
Options parseArgs(List<String> argv, String home) {
  var port = defaultPort;
  var build = '';
  var dist = p.join(home, 'web');
  var locales = getenv('DRAFT_STUDIO_LOCALES') ?? p.join(home, 'locales');
  for (var i = 0; i < argv.length; i++) {
    final cut = argv[i].indexOf('=');
    final flag = cut < 0 ? argv[i] : argv[i].substring(0, cut);
    String value() {
      if (cut >= 0) return argv[i].substring(cut + 1);
      if (i + 1 >= argv.length) {
        throw FormatException('$flag: expected one argument');
      }
      return argv[++i];
    }

    switch (flag) {
      case '--port':
        port = int.parse(value());
      case '--build':
        build = value();
      case '--dist':
        dist = value();
      case '--locales':
        locales = value();
      default:
        throw FormatException('unrecognized argument: ${argv[i]}');
    }
  }
  return (port: port, build: build, dist: dist, locales: locales);
}

/// The parts of the server, from [options] and the environment.
///
/// `DRAFT_STUDIO_JOBS=inline` runs Claude in this process (tests, the E2E
/// harness): no job files. `=files` keeps the job files (grant, deny and retry
/// resume after a restart) but still runs Claude in this process: the E2E
/// restart tests have no systemd.
Deps makeDeps(Options options) {
  final data = defaultDataDir();
  final buildFile = File(p.join(options.dist, 'build-id'));
  final build = options.build.isNotEmpty
      ? options.build
      : buildFile.existsSync()
      ? buildFile.readAsStringSync().trim()
      : 'dev';
  var claude = makeClaude();
  Jobs? jobs;
  final mode = getenv('DRAFT_STUDIO_JOBS');
  if (mode != 'inline') {
    jobs = Jobs(data);
    if (mode != 'files') claude = DurableClaude(claude, jobs, systemdSpawn);
  }
  return Deps(
    store: Store(data),
    claude: claude,
    gmail: makeGmail(data),
    dist: options.dist,
    locales: options.locales,
    build: build,
    jobs: jobs,
  );
}

/// Serves until [stop] sends its first event, then finishes what is being
/// written.
Future<void> serve(Server server, Jobs? jobs, {Stream<Object?>? stop}) async {
  await (stop ?? sigterm()).first;
  await server.close();
  await jobs?.drain(drain);
}

/// Runs [body] so that an error nobody waits for is logged and no more: Python
/// lost one thread to it, Dart would lose the whole server. An error of [body]
/// itself (a port in use) still reaches the caller.
Future<void> guarded(Future<void> Function() body) {
  final done = Completer<void>();
  unawaited(
    runZonedGuarded(() async {
      try {
        await body();
        done.complete();
      } on Object catch (e, stack) {
        done.completeError(e, stack);
      }
    }, (e, stack) => log.severe('uncaught error', e, stack)),
  );
  return done.future;
}

/// Entry point of the server.
Future<void> run(
  List<String> argv, {
  String? home,
  Stream<Object?>? stop,
}) async {
  final options = parseArgs(
    argv,
    home ?? p.dirname(Platform.resolvedExecutable),
  );
  Logger.root.level = Level.INFO;
  final printing = Logger.root.onRecord.listen(printRecord);
  try {
    await guarded(() async {
      final deps = makeDeps(options);
      final server = await makeServer(deps, options.port);
      server
        ..resumeJobs()
        ..resumeHeld();
      unawaited(server.resumeLogin());
      await serve(server, deps.jobs, stop: stop);
    });
  } finally {
    await printing.cancel();
  }
}

/// One log line on stderr, shaped like the Python server's.
void printRecord(LogRecord record) {
  final level = switch (record.level) {
    Level.SEVERE => 'ERROR',
    final other => other.name,
  };
  stderr.writeln('$level ${record.loggerName}: ${record.message}');
  if (record.error != null) stderr.writeln(record.error);
  if (record.stackTrace != null) stderr.writeln(record.stackTrace);
}
