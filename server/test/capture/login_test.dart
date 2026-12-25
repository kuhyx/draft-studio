/// The one-time login command: a headed window on the capture profile that
/// closes by itself. No real chromium: the window is a fake process.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:draft_studio_server/src/capture/login.dart' as login;
import 'package:draft_studio_server/src/capture/wire.dart';
import 'package:draft_studio_server/src/env.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/temp.dart';

/// A chromium process: open until told to exit, or until it is waited for when
/// [closes] is set.
class _Proc implements Process {
  new({this.closes = true});

  final bool closes;
  final Completer<int> _exit = Completer<int>();
  ProcessSignal? killed;
  bool get exited => _exit.isCompleted;

  void exit() {
    if (!exited) _exit.complete(0);
  }

  @override
  Future<int> get exitCode {
    if (closes) exit();
    return _exit.future;
  }

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killed = signal;
    exit();
    return true;
  }

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A logged-in browser: one tab on [url], or a dead connection.
class _Wire implements Wire {
  new(this.url);

  final String url;
  final List<String> _inbox = [];
  bool closed = false;

  @override
  void send(String text) {
    final message = jsonDecode(text) as Map<String, Object?>;
    final result = switch (message['method']) {
      'Target.getTargets' => {
        'targetInfos': [
          {'targetId': 't', 'type': 'page'},
        ],
      },
      'Target.attachToTarget' => {'sessionId': 's'},
      'Runtime.evaluate' => {
        'result': {
          'value': jsonEncode({'url': url, 'ready': true, 'password': false}),
        },
      },
      'Storage.getCookies' => {'cookies': <Object?>[]},
      _ => <String, Object?>{},
    };
    _inbox.add(jsonEncode({'id': message['id'], 'result': result}));
  }

  @override
  Future<String?> next(Duration wait) async =>
      _inbox.isEmpty ? null : _inbox.removeAt(0);

  @override
  void close() => closed = true;
}

class _Clock {
  double now = 0;
  double call() => now;
  Future<void> sleep(Duration time) async {
    now += time.inMicroseconds / Duration.microsecondsPerSecond;
  }
}

Future<String> _closedWatch(
  Process process,
  String profile,
  String url,
) async => 'closed';

void main() {
  late String binary;
  late String profile;
  late StringBuffer out;
  late StringBuffer err;

  setUp(() {
    ownEnvironment();
    binary = p.join(tempDir(), 'chromium');
    File(binary).writeAsStringSync('#!/bin/sh\nexit 0\n');
    Process.runSync('chmod', ['755', binary]);
    environment['DRAFT_STUDIO_CHROMIUM'] = binary;
    profile = p.join(environment['DRAFT_STUDIO_DATA']!, 'capture-profile');
    out = StringBuffer();
    err = StringBuffer();
  });

  Future<int> command(
    List<String> argv, {
    login.StartWindow? start,
    login.Watch watch = _closedWatch,
  }) => login.main(
    argv,
    start: start ?? (_) async => _Proc(),
    watch: watch,
    out: out,
    err: err,
  );

  test('opens a headed window with a DevTools port on the profile', () async {
    final calls = <List<String>>[];
    final code = await command(
      ['login', 'https://panel.example/'],
      start: (argv) async {
        calls.add(argv);
        return _Proc();
      },
    );
    expect(code, 0);
    final argv = calls.single;
    expect(argv.first, binary);
    expect(argv.last, 'https://panel.example/');
    expect(
      argv,
      containsAll([
        '--user-data-dir=$profile',
        '--password-store=basic',
        '--mute-audio',
        '--remote-debugging-port=0',
      ]),
    );
    expect(argv.where((a) => a.startsWith('--headless')), isEmpty);
    expect('$out', contains('closes by itself'));
    expect(FileStat.statSync(profile).mode & 0x1FF, 0x1C0);
  });

  test('the watch gets the process, the profile and the url', () async {
    final got = <Object>[];
    final proc = _Proc();
    await command(
      ['login', 'https://panel.example:8443/a/b'],
      start: (_) async => proc,
      watch: (process, dir, url) async {
        got.addAll([process, dir, url]);
        return 'logged-in';
      },
    );
    expect(got, [proc, profile, 'https://panel.example:8443/a/b']);
    expect(proc.exited, isTrue);
  });

  test('a window that will not close is killed', () async {
    final proc = _Proc(closes: false);
    final outcome = await login.openWindow(
      'https://x/',
      profile,
      binary,
      start: (_) async => proc,
      watch: (_, _, _) async => 'timeout',
      closeTime: const Duration(milliseconds: 10),
    );
    expect(outcome, 'timeout');
    expect(proc.killed, ProcessSignal.sigkill);
  });

  test('without DevTools it waits for kuhy to close the window', () async {
    final proc = _Proc(closes: false);
    var done = false;
    final waiting = login
        .openWindow(
          'https://x/',
          profile,
          binary,
          start: (_) async => proc,
          watch: (_, _, _) async => 'unwatched',
          err: err,
        )
        .then((outcome) {
          done = true;
          return outcome;
        });
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(done, isFalse);
    proc.exit();
    expect(await waiting, 'unwatched');
    expect(proc.killed, isNull);
    expect('$err', contains('close the window yourself'));
  });

  test('a stale DevTools port file is cleared before launch', () async {
    Directory(profile).createSync(recursive: true);
    final port = File(p.join(profile, 'DevToolsActivePort'))
      ..writeAsStringSync('1\n/stale');
    final seen = <bool>[];
    await login.openWindow(
      'https://x/',
      profile,
      binary,
      start: (_) async {
        seen.add(port.existsSync());
        return _Proc();
      },
      watch: _closedWatch,
    );
    expect(seen, [false]);
  });

  test('refusals', () async {
    expect(await command(['login', 'file:///etc']), 2);
    expect(await command(['login']), 2);
    expect('$err', contains('usage'));
    Directory(profile).createSync(recursive: true);
    final lock = Link(p.join(profile, 'SingletonLock'))
      ..createSync('host-$pid');
    expect(await command(['login', 'https://x/']), 2);
    expect('$err', contains('in use'));
    lock.deleteSync();
    Process.runSync('chmod', ['644', binary]);
    expect(await command(['login', 'https://x/']), 3);
    File(binary).deleteSync();
    expect(await command(['login', 'https://x/']), 3);
  });

  test('without sinks it reports on the process streams', () async {
    expect(await login.main([]), 2);
  });

  test('the default start runs the binary and waits for it', () async {
    // `true` stands in for chromium: it exits at once.
    final outcome = await login.openWindow(
      'https://x/',
      profile,
      '/bin/true',
      watch: _closedWatch,
    );
    expect(outcome, 'closed');
  });

  test('the watch waits for the DevTools port, then connects', () async {
    final clock = _Clock();
    final dir = tempDir();
    final urls = <String>[];
    final wire = _Wire('https://x/home');
    final outcome = await login.watchWindow(
      _Proc(closes: false),
      dir,
      'https://x/login',
      clock: clock.call,
      sleep: (time) async {
        await clock.sleep(time);
        if (clock.now > 0.2) {
          File(p.join(dir, 'DevToolsActivePort'))
              .writeAsStringSync('9333\n/devtools/browser/x');
        }
      },
      connect: (url, _) async {
        urls.add(url);
        return wire;
      },
      settle: 0.1,
    );
    expect(outcome, 'logged-in');
    expect(urls, ['ws://127.0.0.1:9333/devtools/browser/x']);
    expect(wire.closed, isTrue);
    // Opened on a login URL: the settle time counts, not the unseen grace.
    expect(clock.now, lessThan(5));
  });

  test('the watch gives up without a port or a connection', () async {
    final clock = _Clock();
    final dir = tempDir();
    final proc = _Proc(closes: false);
    Future<String> watch(Process process) => login.watchWindow(
      process,
      dir,
      'https://x',
      clock: clock.call,
      sleep: clock.sleep,
      connect: (_, _) async => throw const WsClosed('handshake'),
    );
    expect(await watch(proc), 'unwatched');
    expect(clock.now, greaterThanOrEqualTo(login.startS));
    // The window was closed before it ever published a port.
    expect(await watch(_Proc()), 'closed');
    File(p.join(dir, 'DevToolsActivePort'))
        .writeAsStringSync('9333\n/devtools/browser/x');
    expect(await watch(proc), 'unwatched');
  });

  test('a Google login opens without DevTools and is not watched', () async {
    final argvs = <List<String>>[];
    final proc = _Proc();
    final outcome = await login.openWindow(
      'https://business.google.com/add',
      profile,
      binary,
      start: (argv) async {
        argvs.add(argv);
        return proc;
      },
      watch: (_, _, _) async =>
          fail('a Google window must not be watched over DevTools'),
      err: err,
    );
    expect(outcome, 'unwatched');
    expect(proc.exited, isTrue);
    expect(
      argvs.single.where((a) => a.startsWith('--remote-debugging')),
      isEmpty,
    );
    expect('$err', contains('close the window yourself'));
    await command(['login', 'https://google.com']);
    expect('$out', contains('close the window yourself once logged in'));
  });

  test('only Google hosts skip DevTools', () {
    expect(login.plainLogin('https://accounts.google.com/x'), isTrue);
    expect(login.plainLogin('https://google.com'), isTrue);
    expect(login.plainLogin('https://notgoogle.com'), isFalse);
    expect(login.plainLogin('https://panel.example.pl'), isFalse);
    // Read as Python's urlsplit reads it: a bad port does not hide the host.
    expect(login.plainLogin('https://Google.com:abc/'), isTrue);
    expect(login.plainLogin('http://[/'), isFalse);
    expect(
      login.loginArgv('c', 'p', 'https://panel.example.pl'),
      contains('--remote-debugging-port=0'),
    );
  });
}
