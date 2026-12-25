/// `<server binary> capture login <url>`: kuhy logs into a site once, by hand.
///
/// Opens a headed chromium window on the capture profile (same user data dir
/// and cookie key as the headless captures), so the session cookies persist.
/// Claude never sees a password: kuhy types it. The window closes by itself
/// once the login is done (loginwatch.dart), after 10 minutes at the latest;
/// closing it by hand works too. While it is open, captures answer
/// profile-busy.
library;

import 'dart:async';
import 'dart:io';

import 'package:draft_studio_server/src/capture/browser.dart'
    show chromiumPath, holder, profileDir, profileFlags, readEndpoint;
import 'package:draft_studio_server/src/capture/cdp.dart';
import 'package:draft_studio_server/src/capture/cookiejar.dart';
import 'package:draft_studio_server/src/capture/loginwatch.dart';
import 'package:draft_studio_server/src/capture/policy.dart' as policy;
import 'package:draft_studio_server/src/capture/private.dart';
import 'package:draft_studio_server/src/capture/urls.dart';
import 'package:draft_studio_server/src/capture/wire.dart' as wire;
import 'package:draft_studio_server/src/clock.dart';
import 'package:draft_studio_server/src/errors.dart';
import 'package:draft_studio_server/src/store.dart';
import 'package:path/path.dart' as p;

/// Seconds chromium may take to publish its DevTools port.
const startS = 30.0;

/// Seconds a told-to-close chromium may take before it is killed.
const closeS = 5.0;

/// Sites whose sign-in refuses a browser with a DevTools port ("This browser or
/// app may not be secure", kuhy 2026-12-04 on business.google.com): their
/// window opens without one, so nothing watches it and kuhy closes it once
/// logged in. Their login cookies outlive the window, so the captures still
/// find them.
const plainLoginDomains = ['google.com'];

/// Starts the window's process.
typedef StartWindow = Future<Process> Function(List<String> argv);

/// Watches a window: the process, the profile, the URL it opened on. Returns
/// how it ended.
typedef Watch = Future<String> Function(
  Process process,
  String profile,
  String url,
);

/// True when the login for [url] must run in a window without DevTools.
bool plainLogin(String url) {
  final String host;
  try {
    host = hostname(urlsplit(url)) ?? '';
  } on ValueError {
    return false;
  }
  return plainLoginDomains.any((d) => host == d || host.endsWith('.$d'));
}

/// The window's command line; chromium picks the DevTools port (written to the
/// profile).
List<String> loginArgv(
  String binary,
  String profile,
  String url, [
  List<String> extra = const [],
]) => [
  binary,
  ...profileFlags,
  ...extra,
  '--mute-audio',
  if (!plainLogin(url)) '--remote-debugging-port=0',
  '--user-data-dir=$profile',
  '--new-window',
  url,
];

/// Watches [process]'s window until it is done: "logged-in", "timeout",
/// "closed" or "unwatched".
Future<String> watchWindow(
  Process process,
  String profile,
  String url, {
  double Function() clock = monotonic,
  Future<void> Function(Duration) sleep = Future<void>.delayed,
  Future<wire.Wire> Function(String url, Duration timeout) connect =
      wire.connect,
  double settle = settleS,
  double unseen = unseenS,
  double timeout = timeoutS,
}) async {
  var gone = false;
  unawaited(process.exitCode.then((_) => gone = true));
  final deadline = clock() + startS;
  String? endpoint;
  while ((endpoint = readEndpoint(profile)) == null) {
    if (gone) return 'closed';
    if (clock() >= deadline) return 'unwatched';
    await sleep(const Duration(milliseconds: 50));
  }
  final wire.Wire ws;
  try {
    ws = await connect(endpoint!, Duration(seconds: callS.round()));
  } on Exception {
    return 'unwatched';
  }
  final cdp = Cdp(ws, deadline: clock() + callS, clock: clock);
  try {
    return await LoginWatch(
      cdp,
      policy.origin(url),
      CookieJar(profile),
      clock: clock,
      sleep: sleep,
      alive: () => !gone,
      seenLogin: policy.isLoginPage(url, false),
      settle: settle,
      unseen: unseen,
      timeout: timeout,
    ).run();
  } finally {
    cdp.close();
  }
}

Future<Process> _start(List<String> argv) => Process.start(
  argv.first,
  argv.sublist(1),
  mode: ProcessStartMode.inheritStdio,
);

/// Runs the window to its end; returns the watch's outcome. [extra]: more
/// chromium flags (tests: headless).
Future<String> openWindow(
  String url,
  String profile,
  String binary, {
  List<String> extra = const [],
  StartWindow start = _start,
  Watch watch = watchWindow,
  Duration closeTime = const Duration(seconds: 5),
  StringSink? err,
}) async {
  ensurePrivate(profile);
  final port = File(p.join(profile, 'DevToolsActivePort'));
  if (port.existsSync()) port.deleteSync();
  final process = await start(loginArgv(binary, profile, url, extra));
  final outcome = plainLogin(url)
      ? 'unwatched'
      : await watch(process, profile, url);
  if (outcome == 'unwatched') {
    (err ?? stderr).writeln(
      'login: no DevTools connection, close the window yourself when logged in',
    );
    await process.exitCode;
    return outcome;
  }
  await process.exitCode.timeout(
    closeTime,
    onTimeout: () {
      process.kill(ProcessSignal.sigkill);
      return process.exitCode;
    },
  );
  return outcome;
}

/// [argv] is `['login', <url>]`. Exit 0 after the window closed; 2 bad usage,
/// bad URL or profile busy; 3 no chromium.
Future<int> main(
  List<String> argv, {
  StartWindow start = _start,
  Watch watch = watchWindow,
  StringSink? out,
  StringSink? err,
}) async {
  final errors = err ?? stderr;
  if (argv case ['login', final url]) {
    final scheme = Uri.tryParse(url)?.scheme;
    if (scheme != 'http' && scheme != 'https') {
      errors.writeln('login: not an http(s) URL: $url');
      return 2;
    }
    final profile = profileDir(defaultDataDir());
    final pid = holder(profile);
    if (pid != null) {
      errors.writeln('login: capture profile in use by pid $pid: $profile');
      return 2;
    }
    final binary = chromiumPath();
    final found = FileStat.statSync(binary);
    if (found.type == FileSystemEntityType.notFound || found.mode & 0x49 == 0) {
      errors.writeln('login: no chromium at $binary');
      return 3;
    }
    final closes = plainLogin(url)
        ? 'close the window yourself once logged in'
        : 'the window closes by itself';
    (out ?? stdout).writeln(
      'login: log in to $url; $closes. Profile: $profile',
    );
    await openWindow(
      url,
      profile,
      binary,
      start: start,
      watch: watch,
      err: errors,
    );
    return 0;
  }
  errors.writeln('usage: capture login <url>');
  return 2;
}
