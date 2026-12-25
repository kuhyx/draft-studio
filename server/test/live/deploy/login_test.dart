/// A deploy while the login window is open: the window stays, the new server
/// adopts it, the retry runs once. The window is the real `capture login` job
/// in its own unit, on a fake chromium that stays open 12 s: no browser and no
/// window.
@Tags(['live'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:draft_studio_server/src/claude_fake.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/shotreq.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'instance.dart';

const url = 'http://127.0.0.1:9/login';
const origin = 'http://127.0.0.1:9';

/// A first draft waiting on a login, written straight into the data folder.
String _seedHold(Instance instance, String draft) {
  final hold = 'a' * 16;
  final shot = parseShot(shotRequest(url, '').first, key: 'shot-1').toJson();
  final record = {
    'id': hold,
    'draftId': draft,
    'kind': 'draft',
    'status': 'held',
    'created': DateTime.now().millisecondsSinceEpoch / 1000,
    'ask': <String, Object?>{},
    'answer': {'text': 'Hi\n\n[[[IMG:shot-1]]]\n', 'subject': ''},
    'kuhy': url,
    'sources': url,
    'shots': {
      'shot-1': {
        'shot': shot,
        'state': 'login',
        'rid': null,
        'origin': origin,
        'md': null,
        'reason': null,
        'fixes': 0,
      },
    },
    'walks': <String, Object?>{},
    'stripped': <Object?>[],
    'dropped': <Object?>[],
    'result': null,
  };
  final folder = p.join(instance.data, 'drafts', draft, 'held');
  Directory(folder).createSync(recursive: true);
  File(p.join(folder, '$hold.json')).writeAsStringSync(jsonEncode(record));
  return hold;
}

void main() {
  final program = useProgram();

  test('the login window survives a deploy, its retry runs once', () async {
    final instance = await Instance.create(program());
    addTearDown(instance.stop);
    await instance.start();
    final draft =
        (await instance.post('/api/drafts', {'kind': 'text'}))['id']! as String;
    final hold = _seedHold(instance, draft);
    Future<Json> listing() => instance.get('/api/drafts/$draft/held');
    List<Object?> items(Json found, String key) => found[key]! as List<Object?>;
    final held = items(await listing(), 'held');
    expect((held.first! as Json)['login'], [origin]);
    final login = '/api/drafts/$draft/held/$hold/login';
    expect(await instance.post(login, {'origin': origin}), {'started': true});
    final recordFile = File(p.join(instance.data, 'login-window.json'));
    final record = jsonDecode(recordFile.readAsStringSync()) as Json;
    final unit = record['unit']! as String;
    expect(record['hold'], hold);
    expect(await instance.unitActive(unit), isTrue);

    final done = await instance.deploy('b2');
    expect(done.exitCode, 0, reason: '${done.stdout}${done.stderr}');
    expect(
      await instance.unitActive(unit),
      isTrue,
      reason: 'the window died with the server that opened it',
    );
    // The new server knows the window is still open.
    await expectLater(
      instance.post(login, {'origin': origin}),
      throwsA(isA<Refused>().having((e) => e.status, 'status', 409)),
    );

    await until(
      () async {
        final found = await listing();
        return items(found, 'held').isEmpty &&
            items(found, 'released').isNotEmpty;
      },
      'the held answer was never released',
      timeout: const Duration(seconds: 40),
    );
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    expect(items(await listing(), 'released'), hasLength(1));
    final saved = File(
      p.join(instance.data, 'drafts', draft, 'held', '$hold.json'),
    ).readAsStringSync();
    expect((jsonDecode(saved) as Json)['tries'], 1, reason: 'one retry only');
    expect(recordFile.existsSync(), isFalse);
    expect(await instance.unitActive(unit), isFalse);
  });
}
