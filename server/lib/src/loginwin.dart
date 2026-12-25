/// The login window as a unit of its own, written down: a server restart
/// neither closes nor forgets it.
///
/// `capture login <origin>` runs in its own `systemd-run --user` unit
/// (`detach.dart`), so a deploy that restarts the server unit leaves the window
/// open. `<data dir>/login-window.json` is written before the unit starts and
/// removed only after the hold's retry returned. A server that boots finds the
/// file and adopts the window. A retry that ran twice is harmless (a hold that
/// is no longer held ignores it), a lost one leaves the permission card
/// spinning, so the file goes last.
library;

import 'dart:async';
import 'dart:io';

import 'package:draft_studio_server/src/capture/browser.dart';
import 'package:draft_studio_server/src/clock.dart';
import 'package:draft_studio_server/src/detach.dart';
import 'package:draft_studio_server/src/env.dart';
import 'package:draft_studio_server/src/held.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/lock.dart';
import 'package:draft_studio_server/src/log.dart';
import 'package:draft_studio_server/src/storebase.dart';
import 'package:draft_studio_server/src/subprocess.dart';
import 'package:path/path.dart' as p;

/// How long a closed window may keep the profile lock before the retry runs
/// anyway.
const freeWait = Duration(seconds: 5);

/// How often a unit is asked whether it still runs.
const unitNap = Duration(milliseconds: 500);

/// The file in the data dir that names the open window.
const fileName = 'login-window.json';

/// A login window: the unit, or a fake in tests.
abstract interface class Window {
  /// Null while the window is open.
  Future<int?> poll();

  /// Completes once the window is closed.
  Future<int> wait();
}

/// The one window this data dir has open: whose hold it serves, and the unit
/// that runs it.
final class Record {
  /// The window of the hold [hold] of the draft [draftId].
  const new(this.draftId, this.hold, this.origin, this.unit, this.started);

  /// The draft whose hold asked for the login.
  final String draftId;

  /// The hold to retry once the window closed.
  final String hold;

  /// Where the user logs in.
  final String origin;

  /// The systemd unit that runs the window.
  final String unit;

  /// When the window was opened, in seconds.
  final double started;

  /// The file's content.
  Json toJson() => {
    'draftId': draftId,
    'hold': hold,
    'origin': origin,
    'unit': unit,
    'started': started,
  };
}

/// The persisted window, null when there is none (or the file is not ours).
Record? read(String dataDir) => switch (readJson(p.join(dataDir, fileName))) {
  {
    'draftId': final String draftId,
    'hold': final String hold,
    'origin': final String origin,
    'unit': final String unit,
    'started': final num started,
  } =>
    Record(draftId, hold, origin, unit, started.toDouble()),
  _ => null,
};

/// Persists [rec] (atomically).
void write(String dataDir, Record rec) =>
    writeJson(p.join(dataDir, fileName), rec.toJson());

/// The retry ran: forgets the window.
void clear(String dataDir) {
  final file = File(p.join(dataDir, fileName));
  if (file.existsSync()) file.deleteSync();
}

/// A window that is a systemd user unit: open while `systemctl --user
/// is-active` says so.
final class UnitWindow implements Window {
  /// The window run by [unit].
  new(
    this.unit, {
    this.run = runProcess,
    this.sleep = Future<void>.delayed,
    this.nap = unitNap,
  });

  /// The unit's name.
  final String unit;

  /// Runs systemctl.
  final Run run;

  /// Waits between two questions.
  final Future<void> Function(Duration) sleep;

  /// How long to wait between two questions.
  final Duration nap;

  /// Null while the unit is active; 0 once it is gone (a collected unit is
  /// unknown, not active).
  @override
  Future<int?> poll() async {
    final done = await run([
      'systemctl',
      '--user',
      'is-active',
      '--quiet',
      unit,
    ], timeout: const Duration(seconds: 10));
    return done.exitCode == 0 ? null : 0;
  }

  @override
  Future<int> wait() async {
    while (await poll() == null) {
      await sleep(nap);
    }
    return 0;
  }
}

/// Opens the login window for an origin as the unit of the given name.
typedef SpawnWindow = Future<Window> Function(
  String origin,
  String dataDir,
  String unit,
);

/// Re-runs a hold's login and busy captures: draft id, hold id.
typedef Retry = FutureOr<void> Function(String draftId, String hid);

/// The window that an already running unit is.
typedef Adopt = Window Function(String unit);

/// The login command in a unit of its own: neither a request nor a restart of
/// the server stops it.
Future<Window> spawnLogin(
  String origin,
  String dataDir,
  String unit, {
  Run run = runProcess,
  String? program,
}) async {
  await systemdSpawn(
    unit,
    selfCommand(['capture', 'login', origin], executable: program),
    p.join(dataDir, 'login-window.log'),
    // The profile this server captures with.
    environ: {...environment, 'DRAFT_STUDIO_DATA': dataDir},
    run: run,
  );
  return UnitWindow(unit, run: run);
}

/// The one login window this data dir may have open, and the wait for it to
/// close.
final class LoginWindows {
  /// The windows of [dataDir]; [retry] runs once one closed.
  new(
    this.dataDir,
    this.retry, {
    this.spawn = spawnLogin,
    this.freeWait_ = freeWait,
    this.unitWindow = UnitWindow.new,
  }) : profile = profileDir(dataDir);

  /// The server's data dir.
  final String dataDir;

  /// Runs the hold's captures again.
  final Retry retry;

  /// Opens a window.
  final SpawnWindow spawn;

  /// How long the profile may stay locked after the window closed.
  final Duration freeWait_;

  /// Adopts the window of a unit.
  final Adopt unitWindow;

  /// The browser profile the window and the captures share.
  final String profile;

  /// How often the profile lock is looked at.
  Duration pause = const Duration(milliseconds: 100);

  /// The wait for the latest window, for tests and shutdown.
  Future<void> watching = Future.value();

  Window? _window;

  // Two logins asked for at once must not both find the profile free.
  final _lock = Lock();

  Future<bool> _busy() async =>
      (_window != null && await _window!.poll() == null) ||
      holder(profile) != null;

  /// Opens the window; false when the profile is busy. The hold's retry runs
  /// once it closed.
  Future<bool> start(String draftId, String hold, String origin) =>
      _lock.run(() async {
        if (await _busy()) return false;
        final unit = 'ds-login-$hold-${tokenHex(3)}';
        final rec = Record(draftId, hold, origin, unit, now());
        write(dataDir, rec);
        final Window window;
        try {
          window = await spawn(origin, dataDir, unit);
        } on Object {
          clear(dataDir);
          rethrow;
        }
        _window = window;
        watching = _watch(window, rec);
        return true;
      });

  /// At boot: takes over the window the last server opened (null: there was
  /// none).
  ///
  /// Alive, it is waited for; dead, the wait ends at once and the retry it
  /// still owes runs now.
  Future<void>? adopt() {
    final rec = read(dataDir);
    if (rec == null) return null;
    final window = _window = unitWindow(rec.unit);
    return watching = _watch(window, rec);
  }

  Future<void> _watch(Window window, Record rec) async {
    try {
      await window.wait();
      final deadline = monotonic() + freeWait_.inMicroseconds / 1e6;
      while (holder(profile) != null && monotonic() < deadline) {
        await Future<void>.delayed(pause);
      }
      await retry(rec.draftId, rec.hold);
    } on HeldNotFound {
      log.info('login hold ${rec.hold} is gone: nothing to retry');
    } on DraftNotFound {
      log.info('login hold ${rec.hold} is gone: nothing to retry');
    } on Object catch (e, trace) {
      // The file stays: the next server runs the retry again.
      log.severe('login retry failed', e, trace);
      return;
    }
    clear(dataDir);
  }
}
