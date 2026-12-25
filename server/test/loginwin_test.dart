// The login window across a restart: the record, the unit's state, adoption and
// its one retry. No window is ever opened: spawn and systemctl are fakes.
import 'dart:async';
import 'dart:io';

import 'package:draft_studio_server/src/held.dart';
import 'package:draft_studio_server/src/loginwin.dart';
import 'package:draft_studio_server/src/storebase.dart';
import 'package:draft_studio_server/src/subprocess.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart' hide Retry;

import 'support/temp.dart';

class _Window implements Window {
  final closed = Completer<int>();

  @override
  Future<int?> poll() async => closed.isCompleted ? 0 : null;

  @override
  Future<int> wait() => closed.future;
}

/// Answers every command with [codes] in turn, the last one for ever.
Run _run(List<int> codes, [List<List<String>>? seen]) =>
    (argv, {timeout, workingDirectory, env}) async {
      seen?.add(argv);
      return ProcessResult(
        1,
        codes.length > 1 ? codes.removeAt(0) : codes[0],
        '',
        '',
      );
    };

void main() {
  late String data;
  late List<String> retried;
  late _Window window;

  setUp(() {
    ownEnvironment();
    data = tempDir();
    retried = [];
    window = _Window();
  });

  LoginWindows windows({Retry? retry, SpawnWindow? spawn, Adopt? adopt}) =>
      LoginWindows(
        data,
        retry ?? (d, h) => retried.add('$d/$h'),
        spawn: spawn ?? (o, d, u) async => window,
        unitWindow: adopt ?? (u) => window,
        freeWait_: const Duration(milliseconds: 30),
      )..pause = const Duration(milliseconds: 5);

  test('the record round-trips; a foreign file is none', () {
    expect(read(data), isNull);
    write(data, const Record('d', 'h', 'https://x', 'u', 1.5));
    expect(read(data)!.toJson(), {
      'draftId': 'd',
      'hold': 'h',
      'origin': 'https://x',
      'unit': 'u',
      'started': 1.5,
    });
    File(p.join(data, fileName)).writeAsStringSync('[1]');
    expect(read(data), isNull);
    clear(data);
    clear(data); // gone already: nothing to do
    expect(File(p.join(data, fileName)).existsSync(), isFalse);
  });

  test('a unit window is open while the unit is active', () async {
    final seen = <List<String>>[];
    var naps = 0;
    final unit = UnitWindow(
      'u',
      run: _run([0, 0, 3], seen),
      sleep: (_) async => naps++,
    );
    expect(await unit.poll(), isNull);
    expect(await unit.wait(), 0);
    expect(naps, 1);
    expect(seen.first, ['systemctl', '--user', 'is-active', '--quiet', 'u']);
  });

  test('the login command runs in a unit of its own', () async {
    final seen = <List<String>>[];
    final opened = await spawnLogin(
      'https://x',
      data,
      'ds-u',
      run: _run([0], seen),
      program: '/opt/ds',
    );
    expect(opened, isA<UnitWindow>());
    expect(seen.single, contains('--unit=ds-u'));
    expect(seen.single, contains('--setenv=DRAFT_STUDIO_DATA=$data'));
    expect(seen.single.sublist(seen.single.indexOf('--') + 1), [
      '/opt/ds',
      'capture',
      'login',
      'https://x',
    ]);
  });

  test('two logins at once: one window, one retry', () async {
    var spawned = 0;
    final logins = windows(
      spawn: (o, d, u) async {
        spawned++;
        await Future<void>.delayed(const Duration(milliseconds: 10));
        return window;
      },
    );
    final both = await Future.wait([
      logins.start('d', 'h', 'https://x'),
      logins.start('d', 'h2', 'https://x'),
    ]);
    expect(both, [true, false]);
    expect(spawned, 1);
    expect(read(data)!.unit, startsWith('ds-login-h-'));
    window.closed.complete(0);
    await logins.watching;
    expect(retried, ['d/h']);
    expect(read(data), isNull);
  });

  test('a locked profile is busy; the retry only waits so long', () async {
    final logins = windows();
    final lock = Link(p.join(logins.profile, 'SingletonLock'));
    Directory(logins.profile).createSync(recursive: true);
    lock.createSync('host-$pid');
    expect(await logins.start('d', 'h', 'https://x'), isFalse);
    lock.deleteSync();
    expect(await logins.start('d', 'h', 'https://x'), isTrue);
    lock.createSync('host-$pid'); // never freed
    window.closed.complete(0);
    await logins.watching;
    expect(retried, ['d/h']);
  });

  test('a window that did not start is not written down', () async {
    final logins = windows(
      spawn: (o, d, u) async => throw const FileSystemException('no'),
    );
    await expectLater(
      logins.start('d', 'h', 'https://x'),
      throwsA(isA<FileSystemException>()),
    );
    expect(read(data), isNull);
  });

  test('a restart adopts the window and runs the retry it owes', () async {
    expect(windows().adopt(), isNull);
    write(data, const Record('d', 'h', 'https://x', 'u', 1));
    window.closed.complete(0);
    await windows().adopt();
    expect(retried, ['d/h']);
    expect(read(data), isNull);
  });

  test('a gone hold is forgotten, a failed retry is kept', () async {
    window.closed.complete(0);
    write(data, const Record('d', 'h', 'https://x', 'u', 1));
    await windows(retry: (d, h) => throw HeldNotFound(h)).adopt();
    expect(read(data), isNull);
    write(data, const Record('d', 'h', 'https://x', 'u', 1));
    await windows(retry: (d, h) => throw DraftNotFound(d)).adopt();
    expect(read(data), isNull);
    write(data, const Record('d', 'h', 'https://x', 'u', 1));
    await windows(retry: (d, h) => throw StateError('boom')).adopt();
    expect(read(data), isNotNull);
  });
}
