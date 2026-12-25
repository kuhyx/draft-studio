// Launching chromium on the capture profile: lock detection, endpoint
// discovery, shutdown. The process, socket, page and clock are all fakes.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:draft_studio_server/src/capture/browser.dart';
import 'package:draft_studio_server/src/capture/cdp.dart';
import 'package:draft_studio_server/src/capture/errors.dart';
import 'package:draft_studio_server/src/env.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/capture_fakes.dart';
import '../support/temp.dart';

class FakeProc implements Process {
  new({int? exits}) {
    if (exits != null) _exit.complete(exits);
  }

  final Completer<int> _exit = Completer<int>();

  void die() {
    if (!_exit.isCompleted) _exit.complete(0);
  }

  @override
  int get pid => 424242;

  @override
  Future<int> get exitCode => _exit.future;

  @override
  Stream<List<int>> get stdout => const Stream.empty();

  @override
  Stream<List<int>> get stderr => const Stream.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Chromium hangs up as soon as it is asked to close; [log] orders hang-up,
/// kill and our close.
class CloseWire implements Wire {
  new(this.log);

  final List<String> log;
  final List<Json> sent = [];
  final List<String> _inbox = [];
  Map<String, Object?> result = {};
  bool broken = false;
  bool closed = false;

  List<Object?> get methods => [for (final m in sent) m['method']];

  @override
  void send(String text) {
    if (broken) throw const WsClosed('broken pipe');
    final message = jsonDecode(text) as Json;
    sent.add(message);
    if (message['method'] != 'Browser.close') {
      _inbox.add(jsonEncode({'id': message['id'], 'result': result}));
    }
  }

  @override
  Future<String?> next(Duration wait) async {
    if (_inbox.isNotEmpty) return _inbox.removeAt(0);
    log.add('hung up');
    throw const WsClosed('eof');
  }

  @override
  void close() {
    log.add('closed');
    closed = true;
  }
}

/// A Chromium whose process, socket, page and clock are fakes.
class Rig {
  new({
    this.proc,
    this.portText = '9555\n/devtools/browser/abc',
    Object? refuse,
  }) {
    final tmp = tempDir();
    profile = p.join(tmp, 'capture-profile');
    binary = p.join(tmp, 'chromium');
    File(binary).writeAsStringSync('#!/bin/sh\n');
    Process.runSync('chmod', ['755', binary]);
    proc ??= FakeProc();
    wire = CloseWire(log);
    chromium = Chromium(
      profile,
      binary: binary,
      timeout: 5,
      stopTime: const Duration(milliseconds: 20),
      start: (command) async {
        argv = command;
        onStart?.call();
        return proc!;
      },
      clock: () => now,
      sleep: (time) async {
        now += time.inMicroseconds / Duration.microsecondsPerSecond;
        if (portText case final text? when now > 0.2) {
          File(p.join(profile, 'DevToolsActivePort')).writeAsStringSync(text);
        }
        // Lets the exit of a dead process be noticed.
        await Future<void>.delayed(Duration.zero);
      },
      connect: (url, timeout) async {
        urls.add(url);
        if (refuse case final Exception e) throw e;
        return wire;
      },
      opener: (cdp, clock) async {
        seenByOpener.add(wire.methods);
        return page;
      },
      kill: (leader) {
        log.add('killed');
        kills.add(leader.pid);
        proc!.die();
        return true;
      },
    );
  }

  FakeProc? proc;
  String? portText;
  late final String profile;
  late final String binary;
  late final CloseWire wire;
  late final Chromium chromium;
  final FakePage page = FakePage([]);
  List<String> argv = [];
  void Function()? onStart;
  final List<int> kills = [];
  final List<String> log = [];
  final List<String> urls = [];
  final List<List<Object?>> seenByOpener = [];
  double now = 0;

  Future<void> run() => chromium.open((_) async {});
}

void lock(String profile, Object owner) {
  Directory(profile).createSync(recursive: true);
  Link(p.join(profile, 'SingletonLock')).createSync('$owner');
}

void main() {
  test('open launches headless on the profile and closes gracefully', () async {
    final rig = Rig();
    Directory(rig.profile).createSync();
    File(p.join(rig.profile, 'DevToolsActivePort'))
        .writeAsStringSync('1\n/stale');
    final got = await rig.chromium.open((page) async => page);
    expect(got, same(rig.page));
    expect(rig.urls, ['ws://127.0.0.1:9555/devtools/browser/abc']);
    expect(rig.argv.first, rig.binary);
    expect(
      rig.argv,
      containsAll([
        '--headless=new',
        '--remote-debugging-port=0',
        '--user-data-dir=${rig.profile}',
        '--disable-extensions',
      ]),
    );
    expect(rig.argv.where((a) => a.contains('9222')), isEmpty);
    expect(rig.wire.methods, ['Browser.close']);
    expect(rig.wire.closed, isTrue);
    expect(rig.kills, [424242]);
    // The guard kept answering until chromium hung up; our end closed only
    // after the kill.
    expect(rig.log, ['hung up', 'killed', 'closed']);
  });

  test('a body that throws still closes and kills chromium', () async {
    final rig = Rig();
    await expectLater(
      rig.chromium.open((_) async => throw CaptureTimeout()),
      throwsA(isA<CaptureTimeout>()),
    );
    expect(rig.log, ['hung up', 'killed', 'closed']);
  });

  test('no chromium, or one that cannot run', () async {
    final rig = Rig();
    Process.runSync('chmod', ['644', rig.binary]);
    await expectLater(rig.run(), throwsA(isA<NoChromium>()));
    File(rig.binary).deleteSync();
    await expectLater(rig.run(), throwsA(isA<NoChromium>()));
    expect(rig.argv, isEmpty);
  });

  test('a profile held by a live process is busy', () async {
    final rig = Rig();
    lock(rig.profile, 'host-$pid');
    expect(holder(rig.profile), pid);
    expect(rig.chromium.busy(), isTrue);
    await expectLater(rig.run(), throwsA(isA<ProfileBusy>()));
    expect(rig.argv, isEmpty);
  });

  for (final target in const [
    'host-999999999',
    'garbage',
    'host-99999999999999999999999',
  ]) {
    test('a stale or odd lock is ignored: $target', () {
      final rig = Rig();
      lock(rig.profile, target);
      expect(holder(rig.profile), isNull);
      expect(rig.chromium.busy(), isFalse);
    });
  }

  test('chromium that exits early', () async {
    final dead = Rig(proc: FakeProc(exits: 21), portText: null);
    await expectLater(
      dead.run(),
      throwsA(
        isA<ChromiumFailed>().having(
          (e) => '${e.extra['detail']}',
          'detail',
          'exited 21',
        ),
      ),
    );
    // It handed over to the chromium that got the lock first.
    final late = Rig(proc: FakeProc(exits: 0), portText: null);
    late.onStart = () => lock(late.profile, 'host-$pid');
    await expectLater(late.run(), throwsA(isA<ProfileBusy>()));
  });

  test('the endpoint timeout and a refused connection', () async {
    for (final text in const [null, 'x\n/devtools', '9555\nnope', '9555']) {
      final rig = Rig(portText: text);
      await expectLater(rig.run(), throwsA(isA<CaptureTimeout>()));
      expect(rig.kills, isNotEmpty, reason: '$text');
    }
    final rig = Rig(refuse: const SocketException('no'));
    await expectLater(
      rig.run(),
      throwsA(
        isA<ChromiumFailed>().having(
          (e) => '${e.extra['detail']}',
          'detail',
          startsWith('connect'),
        ),
      ),
    );
    expect(rig.kills, isNotEmpty);
  });

  test('a failed close still kills', () async {
    final rig = Rig();
    rig.wire.broken = true;
    await rig.run();
    expect(rig.kills, isNotEmpty);
    expect(rig.wire.closed, isTrue);
  });

  test('the defaults come from the environment', () {
    ownEnvironment();
    environment['DRAFT_STUDIO_CHROMIUM'] = '/x/chromium';
    environment['DRAFT_STUDIO_CAPTURE_TIMEOUT'] = '7';
    final set = Chromium('/p', binary: '', timeout: 0);
    expect((set.binary, set.timeout), ('/x/chromium', 7.0));
    environment
      ..remove('DRAFT_STUDIO_CHROMIUM')
      ..remove('DRAFT_STUDIO_CAPTURE_TIMEOUT');
    final unset = Chromium('/p');
    expect((unset.binary, unset.timeout), (chromium, timeoutS));
    expect(profileDir('/d'), '/d/capture-profile');
  });

  test('session cookies are restored before the page and refreshed before '
      'the close', () async {
    final rig = Rig();
    Directory(rig.profile).createSync();
    const old = {
      'name': 'sid',
      'value': 'old',
      'domain': 'panel.example',
      'path': '/',
    };
    final jar = File(p.join(rig.profile, 'session-cookies.json'))
      ..writeAsStringSync(
        jsonEncode({
          'cookies': [
            {
              'seen': DateTime.now().millisecondsSinceEpoch / 1000,
              'cookie': old,
            },
          ],
        }),
      );
    rig.wire.result = {
      'cookies': [
        {...old, 'value': 'new', 'session': true},
      ],
    };
    await rig.run();
    // Restored before any page exists.
    expect(rig.seenByOpener, [
      ['Storage.setCookies'],
    ]);
    expect(rig.wire.methods, [
      'Storage.setCookies',
      'Storage.getCookies',
      'Browser.close',
    ]);
    final saved = jsonDecode(jar.readAsStringSync()) as Json;
    final first = (saved['cookies']! as List<Object?>).first! as Json;
    expect((first['cookie']! as Json)['value'], 'new');
  });

  test('without a jar the run sends no cookie calls', () async {
    final rig = Rig();
    await rig.run();
    expect('${rig.wire.methods}', isNot(contains('Cookies')));
  });
}
