/// A deploy in the middle of a long ask: the restart happens at once and
/// nothing in flight is lost. Real `systemd --user` units on a throwaway
/// instance.
@Tags(['live'])
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'instance.dart';

void main() {
  final program = useProgram();
  late Instance instance;
  setUp(() async {
    instance = await Instance.create(program());
    addTearDown(instance.stop);
    await instance.start();
  });

  test('a deploy restarts at once and the running ask lands once', () async {
    const text = 'one two three four';
    final (:draft, :answer) = await startAsk(instance, text);
    final watch = Stopwatch()..start();
    final done = await instance.deploy('b2');
    final took = watch.elapsed;
    expect(done.exitCode, 0, reason: '${done.stdout}${done.stderr}');
    expect(took.inSeconds, lessThan(8), reason: 'the deploy waited: $took');
    expect((await instance.get('/version'))['build'], 'b2');
    await expectLandsOnce(instance, draft, answer, text);
    expect(await instance.get('/api/busy'), {
      'busy': false,
      'jobs': <Object?>[],
      'failed': <Object?>[],
    });
  });

  // A shim for `mv` and `rm` records whether release/live resolves after every
  // call: the server must never have a missing release, even for one instant.
  test('the live release is never missing, and old ones are pruned', () async {
    final shim = p.join(instance.root, 'shim');
    final log = p.join(instance.root, 'live-state.log');
    Directory(shim).createSync();
    for (final name in ['mv', 'rm']) {
      final real = (await check(['which', name])).stdout.toString().trim();
      final live = p.join(instance.releases, 'live');
      final script = File(p.join(shim, name))
        ..writeAsStringSync(
          '#!/bin/bash\n$real "\$@"\nrc=\$?\n'
          '[[ -x "$live/draft_studio" && -f "$live/web/index.html" ]] '
          '&& s=present || s=missing\n'
          'echo "$name \$s" >> "$log"\nexit \$rc\n',
        );
      await check(['chmod', '755', script.path]);
    }

    for (final build in ['b2', 'b2', 'b3']) {
      final done = await instance.deploy(build, shim: shim);
      expect(done.exitCode, 0, reason: '${done.stdout}${done.stderr}');
      expect((await instance.get('/version'))['build'], build);
    }
    final live = Link(p.join(instance.releases, 'live')).targetSync();
    expect(live, 'build.b3');
    final kept = [
      for (final e in Directory(instance.releases).listSync(followLinks: false))
        if (e is Directory) p.basename(e.path),
    ];
    expect(kept, hasLength(2), reason: '$kept');
    expect(kept, contains('build.b3'));
    // The redeploy of the live build got a folder of its own.
    expect(kept.where((n) => n.startsWith('build.b2.')), hasLength(1));
    final states = File(log).readAsStringSync();
    expect(states, contains('mv present'), reason: 'no swap was seen');
    expect(states, isNot(contains('missing')), reason: states);
  });
}
