/// Draft studio's own (fake) Claude asks for screenshots; real headless
/// chromium takes them first.
@Tags(['live'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:draft_studio_server/src/api.dart';
import 'package:draft_studio_server/src/claude_fake.dart';
import 'package:draft_studio_server/src/gmail.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/server.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'pngread.dart';
import 'support.dart';

/// Sends one JSON request to the studio and returns (status, body).
typedef _Call = Future<(int, Json)> Function(
  String method,
  String path, [
  Json? body,
]);

void main() {
  final site = useSite();

  /// A server over the rig's store and capture service.
  Future<_Call> studio(Rig rig) async {
    final root = rig.store.root;
    final server = await makeServer(
      Deps(
        store: rig.store,
        claude: FakeClaude(),
        gmail: FakeGmail(p.join(root, 'gmail.json')),
        dist: root,
        locales: root,
        build: 'live',
      ),
      0,
      captures: rig.service,
      spawn: (origin, dataDir, unit) =>
          fail('a test tried to open a real login window'),
    );
    // No client timeout: one propose may run several captures, each a fresh
    // chromium, and the editor waits for it too.
    final client = HttpClient();
    addTearDown(() async {
      client.close(force: true);
      await server.close();
    });
    Future<(int, Json)> send(String method, String path, [Json? body]) async {
      final request = await client.open(method, '127.0.0.1', server.port, path);
      if (body != null) {
        final bytes = utf8.encode(jsonEncode(body));
        request.headers.contentType = ContentType.json;
        request
          ..contentLength = bytes.length
          ..add(bytes);
      }
      final response = await request.close();
      final text = await utf8.decodeStream(response);
      return (response.statusCode, jsonDecode(text) as Json);
    }

    return send;
  }

  Future<(int, Json)> propose(_Call call, Rig rig, String text) {
    rig.store.save(rig.draft, {
      'text': text,
      'brief': 'Poradnik',
      'phase': 'editing',
    });
    return call('POST', '/api/drafts/${rig.draft}/propose', {
      'text': text,
      'from': 0,
      'to': text.length,
      'instruction': '[shot]',
    });
  }

  Uint8List imageOf(Rig rig, Object? replacement) {
    final name = [
      for (final a in rig.store.listAssets(rig.draft))
        if ('$replacement'.contains('(assets/${a['name']})')) a['name'],
    ].single;
    return asset(rig, name);
  }

  Future<Json> released(_Call call, Rig rig) async {
    final (_, listing) = await call('GET', '/api/drafts/${rig.draft}/held');
    expect(listing['held'], isEmpty, reason: '$listing');
    return (listing['released']! as List).single as Json;
  }

  String saveText() => 'Otworzyć ${site().base}/index.html i kliknąć „Zapisz”.';

  Json heldRequest(Json body) =>
      ((body['held']! as Json)['requests']! as List).first as Json;

  test('a proposal arrives with a real highlighted screenshot', () async {
    final rig = newRig();
    final call = await studio(rig);
    // "Pokaz szczegoly" is not on the page: chromium's `seen` labels let
    // Claude fix it.
    final text =
        'Otworzyć ${site().base}/index.html i kliknąć „Pokaz szczegoly”.';
    final (status, prop) = await propose(call, rig, text);
    expect(status, 200, reason: '$prop');
    final replacement = prop['replacement']! as String;
    expect(
      replacement,
      startsWith('$text\n\n![Pokaz szczegoly](assets/shot-1-'),
    );
    final (width, height, red) = redPixels(imageOf(rig, replacement));
    expect((width, height), (2560, 1600));
    expect(red, greaterThan(3000));
    expect(prop['dropped'], isEmpty);
    expect(replacement, isNot(contains('IMG')));
  });

  test('a capture needing permission is held then granted', () async {
    final rig = newRig();
    final call = await studio(rig);
    final sent = site().count('POST /api/save');
    final (status, body) = await propose(call, rig, saveText());
    expect(status, 202, reason: '$body');
    final req = heldRequest(body);
    expect(
      (req['reason'], req['detail']),
      ('request', 'POST ${site().base}/api/save'),
    );
    expect(site().count('POST /api/save'), sent); // held: nothing was sent
    final (granted, said) = await call(
      'POST',
      '/api/captures/${req['id']}/grant',
      {},
    );
    expect(granted, 200, reason: '$said');
    expect(site().count('POST /api/save'), sent + 1);
    final out = await released(call, rig);
    expect(out['span'], saveText());
    expect(out['dropped'], isEmpty);
    expect(redPixels(imageOf(rig, out['replacement'])).$3, greaterThan(3000));
  });

  test('a denied capture releases the text with its image', () async {
    final rig = newRig();
    final call = await studio(rig);
    final sent = site().count('POST /api/save');
    final (status, body) = await propose(call, rig, saveText());
    expect(status, 202, reason: '$body');
    final id = heldRequest(body)['id'];
    final (denied, said) = await call('POST', '/api/captures/$id/deny', {});
    expect(denied, 200, reason: '$said');
    final out = await released(call, rig);
    expect(
      out['replacement'],
      startsWith('${saveText()}\n\n![Zapisz](assets/shot-1-'),
    );
    expect(out['dropped'], isEmpty);
    // Shot anyway, the click outlined.
    expect(redPixels(imageOf(rig, out['replacement'])).$3, greaterThan(3000));
    // The denied write stayed blocked.
    expect(site().count('POST /api/save'), sent);
  });
}
