/// Two deploys with the real build (scripts/build.sh: the server compiled, the
/// Flutter page built), from a copy of this repo state, each swapping and
/// restarting while an ask runs. A build takes minutes; the queue for a build
/// slot can take longer.
@Tags(['live'])
library;

import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'instance.dart';

/// The repo as it stands now (tracked and new files, edits included), without
/// .git or anything built.
Future<String> _copyRepo(String to) async {
  final listed = await check([
    'git',
    '-C',
    repo,
    'ls-files',
    '-z',
    '--cached',
    '--others',
    '--exclude-standard',
  ]);
  for (final name in listed.stdout.toString().split('\x00')) {
    final source = File(p.join(repo, name));
    if (name.isEmpty || !source.existsSync()) continue;
    final target = p.join(to, name);
    Directory(p.dirname(target)).createSync(recursive: true);
    source.copySync(target);
  }
  return to;
}

/// `mv` and `rm` that log whether release/live resolves after every call. `mv`
/// also stops before the swap: it leaves `at-swap` and waits for `go`, so the
/// test can start an ask that the restart then cuts.
Future<String> _shim(Instance instance, String log) async {
  final shim = p.join(instance.root, 'shim');
  Directory(shim).createSync();
  final live = p.join(instance.releases, 'live');
  for (final name in ['mv', 'rm']) {
    final real = (await check(['which', name])).stdout.toString().trim();
    final hold = name == 'mv'
        ? 'if [[ "\$*" == *live.next* ]]; then\n'
              '  touch "${instance.root}/at-swap"\n'
              '  for _ in {1..600}; do\n'
              '    [[ -e "${instance.root}/go" ]] && break; sleep 0.1\n'
              '  done\n'
              'fi\n'
        : '';
    final script = File(p.join(shim, name))
      ..writeAsStringSync(
        '#!/bin/bash\n$hold$real "\$@"\nrc=\$?\n'
        '[[ -x "$live/draft_studio" && -f "$live/web/index.html" ]] '
        '&& s=present || s=missing\n'
        'echo "$name \$s" >> "$log"\nexit \$rc\n',
      );
    await check(['chmod', '755', script.path]);
  }
  return shim;
}

List<String> _releases(Instance instance) => [
  for (final e in Directory(instance.releases).listSync(followLinks: false))
    if (e is Directory) p.basename(e.path),
]..sort();

void main() {
  final program = useProgram();

  test(
    'real builds swap while an ask runs, and the last two are kept',
    () async {
      final instance = await Instance.create(program());
      addTearDown(instance.stop);
      await instance.start();
      final copy = await _copyRepo(p.join(instance.root, 'repo'));
      final log = p.join(instance.root, 'live-state.log');
      final shim = await _shim(instance, log);
      final atSwap = File(p.join(instance.root, 'at-swap'));
      final go = File(p.join(instance.root, 'go'));

      for (final (build, text) in [
        ('c1', 'one two three four'),
        ('c2', 'five six seven eight'),
      ]) {
        ProcessResult? done;
        final deploy = instance
            .deploy(build, from: copy, real: true, shim: shim)
            .then((result) => done = result);
        await until(
          () => atSwap.existsSync() || done != null,
          'the build of $build never reached the swap',
          timeout: const Duration(minutes: 15),
        );
        expect(done, isNull, reason: '${done?.stdout}${done?.stderr}');
        final (:draft, :answer) = await startAsk(instance, text);
        go.createSync();
        final result = await deploy;
        expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
        expect((await instance.get('/version'))['build'], build);
        expect(
          Link(p.join(instance.releases, 'live')).targetSync(),
          'build.$build',
        );
        await expectLandsOnce(instance, draft, answer, text);
        atSwap.deleteSync();
        go.deleteSync();
      }

      expect(_releases(instance), ['build.c1', 'build.c2']);
      final states = File(log).readAsStringSync();
      expect(states, contains('mv present'), reason: 'no swap was seen');
      expect(states, isNot(contains('missing')), reason: states);
    },
    timeout: const Timeout(Duration(minutes: 35)),
  );
}
