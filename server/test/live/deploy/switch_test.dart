/// The switch itself: the PYTHON server starts a Claude call and holds an
/// answer, scripts/deploy.sh restarts the unit as the Dart server on the same
/// data folder, and both are taken up.
@Tags(['live'])
library;

import 'package:draft_studio_server/src/json.dart';
import 'package:test/test.dart';

import '../capture/support.dart' show findChromium, useSite;
import 'instance.dart';

/// The units of the jobs' Claude calls that are loaded now.
Future<Set<String>> _callUnits(Instance instance) async {
  final found = <String>{};
  for (final job in instance.jobs()) {
    final done = await check([
      'systemctl',
      '--user',
      'list-units',
      '--all',
      '--plain',
      '--no-legend',
      'ds-call-$job-*',
    ]);
    for (final line in done.stdout.toString().split('\n')) {
      if (line.trim().isNotEmpty) found.add(line.trim().split(' ').first);
    }
  }
  return found;
}

void main() {
  final program = useProgram();
  final site = useSite();

  test('a Python call and a held answer are taken up by Dart', () async {
    final instance = await Instance.create(program(), slow: '15');
    addTearDown(instance.stop);
    // Captures use real chromium, headless whatever the caller asks.
    await instance.prepare(
      chromium: '#!/bin/sh\nexec ${findChromium()} --headless=new "\$@"\n',
    );
    await instance.makeSource('b1');
    // The Python server, as before the switch.
    instance.serve(
      'env DRAFT_STUDIO_LOCALES="$repo/locales" python3 -m draft_studio '
      '--build b1 --dist "${instance.source}/web"',
    );
    await instance.startUnit('b1');

    // An answer that waits on kuhy's permission.
    final held =
        (await instance.post('/api/drafts', {'kind': 'text'}))['id']! as String;
    final asked = 'Otworzyć ${site().base}/index.html i kliknąć „Zapisz”.';
    await instance.post('/api/drafts/$held', {
      'text': asked,
      'brief': 'Poradnik',
      'phase': 'editing',
    }, method: 'PUT');
    final proposed = await instance.post('/api/drafts/$held/propose', {
      'text': asked,
      'from': 0,
      'to': asked.length,
      'instruction': '[shot]',
    }, timeout: const Duration(seconds: 90));
    final request =
        ((proposed['held']! as Json)['requests']! as List).single! as Json;
    final rid = request['id']! as String;
    expect(site().count('POST /api/save'), 0);

    // A Claude call that is still running.
    const text = 'one two three four';
    final (:draft, :answer) = await startAsk(instance, text);
    await until(
      () async => (await _callUnits(instance)).isNotEmpty,
      'the Python server started no call unit',
    );
    final before = await _callUnits(instance);

    instance.serveRelease();
    final done = await instance.deploy('d1');
    expect(done.exitCode, 0, reason: '${done.stdout}${done.stderr}');
    expect((await instance.get('/version'))['build'], 'd1');
    expect(
      (await _callUnits(instance)).difference(before),
      isEmpty,
      reason: 'the call was started a second time',
    );
    await expectLandsOnce(instance, draft, answer, text);

    Future<Json> listing() => instance.get('/api/drafts/$held/held');
    expect((await listing())['held'], hasLength(1));
    await instance.post(
      '/api/captures/$rid/grant',
      <String, Object?>{},
      timeout: const Duration(seconds: 90),
    );
    await until(
      () async => ((await listing())['released']! as List).isNotEmpty,
      'the held answer was never released',
      timeout: const Duration(seconds: 90),
    );
    final found = await listing();
    expect(found['held'], isEmpty);
    final released = (found['released']! as List).single! as Json;
    expect(released['span'], asked);
    expect(released['dropped'], isEmpty);
    expect(released['replacement'], contains('(assets/shot-1-'));
    expect(site().count('POST /api/save'), 1);
  });
}
