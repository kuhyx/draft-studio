/// Headless chromium on the capture profile, reached over DevTools on a port
/// chromium picks.
///
/// The profile (data dir/capture-profile) keeps the cookies kuhy's one-time
/// login left there (login.dart). Chromium allows one process per profile and a
/// second one would hand its URL to the first, maybe the headed login window on
/// kuhy's screen, so a live SingletonLock owner means [ProfileBusy] before
/// launch. `--remote-debugging-port=0` makes chromium pick a free port and
/// write it to `<profile>/DevToolsActivePort`: no race, never 9222, never
/// kuhy's display.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:draft_studio_server/src/capture/arm.dart';
import 'package:draft_studio_server/src/capture/cdp.dart';
import 'package:draft_studio_server/src/capture/cookiejar.dart';
import 'package:draft_studio_server/src/capture/errors.dart';
import 'package:draft_studio_server/src/capture/page.dart';
import 'package:draft_studio_server/src/capture/private.dart';
import 'package:draft_studio_server/src/capture/wire.dart' as wire;
import 'package:draft_studio_server/src/clock.dart';
import 'package:draft_studio_server/src/env.dart';
import 'package:draft_studio_server/src/group.dart';
import 'package:path/path.dart' as p;

/// `/usr/local/bin/chromium` is a hosts-file wrapper on kuhy's box: use the
/// real binary.
const chromium = '/usr/bin/chromium';

/// The longest one capture runs, in seconds.
const timeoutS = 45.0;

/// The longest each step of closing chromium takes, in seconds.
const stopS = 5.0;

/// `basic`: the same fixed cookie key headed (login) and headless (capture)
/// runs use; the OS keyring is not reachable the same way from both.
const profileFlags = [
  '--disable-extensions',
  '--no-first-run',
  '--no-default-browser-check',
  '--password-store=basic',
];

/// What makes the capture's chromium invisible and quiet.
const headlessFlags = [
  '--headless=new',
  '--remote-debugging-port=0',
  '--disable-gpu',
  '--hide-scrollbars',
  '--mute-audio',
  '--disable-background-networking',
  '--window-size=1280,800',
];

/// The capture profile inside the data dir.
String profileDir(String root) => p.join(root, 'capture-profile');

/// $DRAFT_STUDIO_CHROMIUM (shared with PDF export), else [chromium].
String chromiumPath() => getenv('DRAFT_STUDIO_CHROMIUM') ?? chromium;

/// PID of the live process holding the profile lock, else null.
int? holder(String profile) {
  final String target;
  try {
    target = Link(p.join(profile, 'SingletonLock')).targetSync();
  } on FileSystemException {
    return null;
  }
  final digits = target.substring(target.lastIndexOf('-') + 1);
  if (!RegExp(r'^[0-9]+$').hasMatch(digits)) return null;
  final pid = int.tryParse(digits);
  return pid != null && Directory('/proc/$pid').existsSync() ? pid : null;
}

/// The browser's DevTools websocket URL once chromium wrote
/// DevToolsActivePort, else null.
String? readEndpoint(String profile) {
  final file = File(p.join(profile, 'DevToolsActivePort'));
  final lines = file.existsSync()
      ? file.readAsStringSync().split('\n')
      : const <String>[];
  if (lines.length >= 2 &&
      RegExp(r'^[0-9]+$').hasMatch(lines[0]) &&
      lines[1].startsWith('/')) {
    return 'ws://127.0.0.1:${lines[0]}${lines[1]}';
  }
  return null;
}

/// What the service needs to get a browser tab.
abstract interface class Launcher {
  /// The login window (or another chromium) holds the profile.
  bool busy();

  /// Runs [body] on a ready page; the browser is gone when it ends, however it
  /// ends.
  Future<T> open<T>(Future<T> Function(Page page) body);
}

/// The launcher that runs chromium.
class Chromium implements Launcher {
  /// Chromium on [profile]; the rest is what a test replaces.
  new(
    this.profile, {
    String? binary,
    double? timeout,
    this.start = startGroup,
    this.clock = monotonic,
    this.sleep = Future<void>.delayed,
    this.connect = wire.connect,
    this.opener = openPage,
    this.kill = killGroup,
    this.stopTime = const Duration(seconds: 5),
  }) : binary = binary == null || binary.isEmpty ? chromiumPath() : binary,
       timeout = timeout == null || timeout == 0
           ? double.parse(getenv('DRAFT_STUDIO_CAPTURE_TIMEOUT') ?? '$timeoutS')
           : timeout;

  /// The profile directory.
  final String profile;

  /// The chromium to run.
  final String binary;

  /// Seconds one capture may take.
  final double timeout;

  /// Starts chromium as the leader of its own process group.
  final Future<Process> Function(List<String> argv) start;

  /// Seconds that only go up.
  final double Function() clock;

  /// Waits.
  final Future<void> Function(Duration) sleep;

  /// Opens the DevTools socket.
  final Future<Wire> Function(String url, Duration timeout) connect;

  /// Arms the browser and opens the tab.
  final Future<Page> Function(Cdp cdp, double Function() clock) opener;

  /// Kills chromium's whole process group.
  final bool Function(Process leader) kill;

  /// How long closing waits at each step ([stopS]).
  final Duration stopTime;

  @override
  bool busy() => holder(profile) != null;

  Future<String> _endpoint(int? Function() exited, double deadline) async {
    while (true) {
      if (readEndpoint(profile) case final url?) return url;
      if (exited() case final code?) {
        if (busy()) throw ProfileBusy();
        throw ChromiumFailed('exited $code');
      }
      if (clock() >= deadline) throw CaptureTimeout();
      await sleep(const Duration(milliseconds: 50));
    }
  }

  /// Close gracefully (cookies reach disk), then kill whatever is left of the
  /// group.
  ///
  /// The guard answers until chromium itself hangs up ([Cdp.drain]), and our
  /// end of the socket closes only once the group is dead: a page never
  /// outlives the interception.
  Future<void> _stop(Process process, Cdp? cdp) async {
    Future<void> gone() =>
        process.exitCode.then<void>((_) {}).timeout(stopTime, onTimeout: () {});
    try {
      if (cdp != null) {
        try {
          await _refreshJar(cdp);
          cdp.send('Browser.close');
          await cdp.drain(stopTime);
        } on CaptureError {
          // It is killed below anyway.
        }
      }
      await gone();
    } finally {
      kill(process);
      await gone();
      cdp?.close();
    }
  }

  /// Keep the session cookies a login left (cookiejar.dart); a capture's own
  /// deadline may be spent.
  Future<void> _refreshJar(Cdp cdp) async {
    final jar = CookieJar(profile);
    if (jar.exists()) {
      cdp.deadline =
          clock() + stopTime.inMicroseconds / Duration.microsecondsPerSecond;
      await jar.save(cdp);
    }
  }

  @override
  Future<T> open<T>(Future<T> Function(Page page) body) async {
    final deadline = clock() + timeout;
    final found = FileStat.statSync(binary);
    if (found.type == FileSystemEntityType.notFound || found.mode & 0x49 == 0) {
      throw NoChromium();
    }
    if (busy()) throw ProfileBusy();
    ensurePrivate(profile);
    final port = File(p.join(profile, 'DevToolsActivePort'));
    if (port.existsSync()) port.deleteSync();
    final process = await start([
      binary,
      ...headlessFlags,
      ...profileFlags,
      '--user-data-dir=$profile',
      'about:blank',
    ]);
    // Read and dropped: a full pipe would stall chromium.
    process.stdout.drain<void>().ignore();
    process.stderr.drain<void>().ignore();
    int? code;
    unawaited(process.exitCode.then((value) => code = value));
    Cdp? cdp;
    try {
      final url = await _endpoint(() => code, deadline);
      final Wire ws;
      try {
        ws = await connect(url, span(max(deadline - clock(), 0.1)));
      } on Exception catch (e) {
        throw ChromiumFailed('connect: $e');
      }
      final session = cdp = Cdp(ws, deadline: deadline, clock: clock);
      // Before the first page exists: a fresh context never gets them.
      await CookieJar(profile).load(session);
      return await body(await opener(session, clock));
    } finally {
      await _stop(process, cdp);
    }
  }
}
