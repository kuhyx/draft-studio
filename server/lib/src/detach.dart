/// Starts a command as its own transient `systemd --user` unit, so no restart
/// of the server can stop it.
///
/// A new session is not enough: the draft-studio unit stops its whole cgroup
/// on every restart or deploy. A unit started with `systemd-run` lives in a
/// cgroup of its own and is collected by systemd when it ends.
library;

import 'dart:io';

import 'package:draft_studio_server/src/env.dart';
import 'package:draft_studio_server/src/errors.dart';
import 'package:draft_studio_server/src/subprocess.dart';
import 'package:path/path.dart' as p;

/// What a detached command may inherit from the server besides its own
/// `DRAFT_STUDIO_` settings: the tools and the user's session.
const passEnv = {
  'PATH',
  'HOME',
  'LANG',
  'DISPLAY',
  'XAUTHORITY',
  'WAYLAND_DISPLAY',
  'XDG_RUNTIME_DIR',
  'DBUS_SESSION_BUS_ADDRESS',
};

/// How long systemd may take to start a unit.
const startTimeout = Duration(seconds: 20);

/// Starts a command as the unit named `unit`, its output appended to `log`.
typedef Spawn = Future<void> Function(
  String unit,
  List<String> argv,
  String? log,
);

/// The unit could not be started (no systemd-run, name taken, user manager
/// down).
class DetachError extends RuntimeError {
  /// The unit did not start because of [message].
  const new([super.message]);
}

/// Starts [argv] as the unit [unit]; returns once it is started.
Future<void> systemdSpawn(
  String unit,
  List<String> argv,
  String? log, {
  String? cwd,
  Run run = runProcess,
  Map<String, String>? environ,
}) async {
  final cmd = [
    'systemd-run',
    '--user',
    '--collect',
    '--quiet',
    '--unit=$unit',
    '--working-directory=${cwd ?? Directory.current.path}',
    for (final MapEntry(:key, :value) in (environ ?? environment).entries)
      if (passEnv.contains(key) || key.startsWith('DRAFT_STUDIO_'))
        '--setenv=$key=$value',
    if (log != null)
      for (final stream in ['StandardOutput', 'StandardError'])
        '--property=$stream=append:$log',
    '--',
    ...argv,
  ];
  final ProcessResult done;
  try {
    done = await run(cmd, timeout: startTimeout);
  } on Exception catch (e) {
    throw DetachError('systemd-run: $e');
  }
  if (done.exitCode != 0) {
    throw DetachError(
      'systemd-run exited ${done.exitCode}: ${errorTail(done, 300)}',
    );
  }
}

/// The command that starts this same program with [args].
///
/// The release is one executable; from the sources it is `dart` with the
/// script (both can be given for tests).
List<String> selfCommand(List<String> args, {String? executable, Uri? script}) {
  final program = executable ?? Platform.resolvedExecutable;
  return [
    program,
    if (p.basename(program).startsWith('dart'))
      (script ?? Platform.script).toFilePath(),
    ...args,
  ];
}
