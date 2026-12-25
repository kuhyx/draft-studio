/// Image routes (upload, list, serve) and the static files.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:draft_studio_server/src/api.dart';
import 'package:draft_studio_server/src/claude_fake.dart';
import 'package:draft_studio_server/src/files.dart';
import 'package:draft_studio_server/src/gmail.dart';
import 'package:draft_studio_server/src/store.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/app.dart';
import 'support/imgdata.dart';
import 'support/temp.dart';

typedef _Raw = (int status, Map<String, String> headers, List<int> body);

/// One request on its own socket; the path goes out byte for byte.
Future<_Raw> _raw(
  App app,
  String method,
  String path, {
  List<int>? body,
  Map<String, String> headers = const {},
}) async {
  final socket = await Socket.connect('127.0.0.1', app.port);
  final sent = {
    'Host': '127.0.0.1:${app.port}',
    'Connection': 'close',
    if (body != null) 'Content-Length': '${body.length}',
    ...headers,
  };
  socket.write('$method $path HTTP/1.1\r\n');
  sent.forEach((key, value) => socket.write('$key: $value\r\n'));
  socket.write('\r\n');
  if (body != null) socket.add(body);
  final got = <int>[];
  final done = Completer<_Raw>();
  void finish() {
    if (done.isCompleted) return;
    final text = latin1.decode(got);
    final end = text.indexOf('\r\n\r\n');
    if (end < 0) return;
    final lines = text.substring(0, end).split('\r\n');
    final answer = {
      for (final line in lines.skip(1))
        line.substring(0, line.indexOf(':')).toLowerCase(): line
            .substring(line.indexOf(':') + 1)
            .trim(),
    };
    final rest = got.sublist(end + 4);
    final length = int.tryParse(answer['content-length'] ?? '');
    if (length != null && rest.length < length) return;
    done.complete((int.parse(lines.first.split(' ')[1]), answer, rest));
  }

  socket.listen(
    (chunk) {
      got.addAll(chunk);
      if (got.length < 4096) finish();
    },
    onDone: finish,
    onError: (Object _) => finish(),
  );
  try {
    return await done.future.timeout(const Duration(seconds: 10));
  } finally {
    socket.destroy();
  }
}

Future<(int, Object?)> _upload(
  App app,
  String id,
  String name,
  List<int> data, [
  String type = 'image/png',
]) async {
  final response = await app.open(
    'POST',
    '/api/drafts/$id/assets?$name',
    bytes: data,
    headers: {'Content-Type': type},
  );
  return (
    response.statusCode,
    jsonDecode(await utf8.decodeStream(response)) as Object?,
  );
}

Future<String> _draft(App app) async {
  final (_, made) = await app.call('POST', '/api/drafts', {'kind': 'text'});
  return (made! as Map)['id'] as String;
}

Future<String> _named(App app, String id, String name, List<int> data) async {
  final (status, out) = await _upload(app, id, 'name=$name', data);
  expect(status, 200);
  return (out! as Map)['name'] as String;
}

void main() {
  group('routes', () {
    late App app;
    late String id;
    setUp(() async {
      app = await startApp();
      id = await _draft(app);
    });

    test('upload, serve and list', () async {
      final (status, out) = await _upload(app, id, 'name=shot%201.png', png());
      expect(status, 200);
      final name = (out! as Map)['name'] as String;
      expect(name, allOf(startsWith('shot-1-'), endsWith('.png')));
      expect((out as Map)['md'], '![](assets/$name)');
      final (code, headers, body) = await _raw(
        app,
        'GET',
        '/api/drafts/$id/assets/$name',
      );
      expect(code, 200);
      expect(body, png());
      expect(headers['content-type'], 'image/png');
      expect(headers['x-content-type-options'], 'nosniff');
      expect(headers['cache-control'], contains('max-age'));
      final (_, listed) = await app.call('GET', '/api/drafts/$id/assets');
      expect(listed, {
        'assets': [
          {'name': name, 'size': png().length, 'type': 'image/png'},
        ],
      });
      final (_, draft) = await app.call('GET', '/api/drafts/$id');
      expect(((draft! as Map)['meta'] as Map)['version'], 0);
    });

    test('same bytes keep one file; the type is sniffed', () async {
      final first = await _named(app, id, 'a.png', png());
      expect(await _named(app, id, 'b.png', png()), first);
      final lies = await _named(app, id, 'lies.png', jpeg);
      expect(lies, endsWith('.jpg'));
      final (_, headers, _) = await _raw(
        app,
        'GET',
        '/api/drafts/$id/assets/$lies',
      );
      expect(headers['content-type'], 'image/jpeg');
      for (final query in ['name=', '', '&x']) {
        final (status, out) = await _upload(app, id, query, gif, 'image/gif');
        expect(status, 200, reason: query);
        expect((out! as Map)['name'], startsWith('image-'), reason: query);
      }
      expect(app.store.listAssets(id), hasLength(3));
    });

    test('bad type and size', () async {
      const bad = {'error': 'bad-image'};
      final (status, out) = await _upload(
        app,
        id,
        'name=x.svg',
        svg,
        'image/svg+xml',
      );
      expect((status, out), (400, out));
      expect(out, bad);
      final (code, text) = await _upload(
        app,
        id,
        'name=x.png',
        png(),
        'text/plain',
      );
      expect(code, 415);
      expect(text, bad);
      final (large, headers, body) = await _raw(
        app,
        'POST',
        '/api/drafts/$id/assets?name=big.png',
        body: png(),
        headers: {
          'Content-Type': 'image/png',
          'Content-Length': '${maxAssetBytes + 1}',
        },
      );
      expect(large, 413);
      expect(jsonDecode(utf8.decode(body)), {'error': 'too-large'});
      expect(headers['connection'], 'close');
      final big = Uint8List(maxAssetBytes)..setAll(0, png());
      expect((await _upload(app, id, 'name=edge.png', big)).$1, 200);
      final (empty, none) = await _upload(app, id, 'name=x.png', const []);
      expect(empty, 400);
      expect(none, bad);
      expect(app.store.listAssets(id), hasLength(1));
    });

    test('a length is required', () async {
      final (status, _, body) = await _raw(
        app,
        'POST',
        '/api/drafts/$id/assets?name=a.png',
        headers: {'Content-Type': 'image/png'},
      );
      expect(status, 411);
      expect(jsonDecode(utf8.decode(body)), {'error': 'no-length'});
    });

    test('traversal and unknowns', () async {
      await app.call('PUT', '/api/drafts/$id', {'text': 'secret'});
      final name = await _named(app, id, 'a.png', png());
      for (final path in [
        '/api/drafts/$id/assets/../draft.md',
        '/api/drafts/$id/assets/..%2Fdraft.md',
        '/api/drafts/$id/assets/%2e%2e%2fmeta.json',
        '/api/drafts/$id/assets/..',
        '/api/drafts/$id/assets/.hidden.png',
        '/api/drafts/$id/assets/missing.png',
        '/api/drafts/$id/assets/$name/x',
        '/api/drafts/..%2f..%2fetc/assets/$name',
        '/api/drafts/000000000000/assets/$name',
        '/api/drafts/000000000000/assets',
      ]) {
        final (status, _, body) = await _raw(app, 'GET', path);
        expect(status, 404, reason: path);
        expect(latin1.decode(body), isNot(contains('secret')), reason: path);
      }
      final (gone, _) = await _upload(app, '000000000000', 'name=a.png', png());
      expect(gone, 404);
      final one = '/api/drafts/$id/assets/$name';
      expect((await _raw(app, 'DELETE', one)).$1, 404);
      final (posted, _, _) = await _raw(
        app,
        'POST',
        one,
        body: png(),
        headers: {'Content-Type': 'image/png'},
      );
      expect(posted, 404);
      final (put, _, _) = await _raw(
        app,
        'PUT',
        '/api/drafts/$id/assets',
        body: utf8.encode('{}'),
      );
      expect(put, 404);
    });

    test('host and origin are checked', () async {
      final name = await _named(app, id, 'a.png', png());
      const evil = {'Host': 'evil.com'};
      for (final path in ['assets/$name', 'assets']) {
        final (status, _, _) = await _raw(
          app,
          'GET',
          '/api/drafts/$id/$path',
          headers: evil,
        );
        expect(status, 403, reason: path);
      }
      final (status, _, _) = await _raw(
        app,
        'POST',
        '/api/drafts/$id/assets?name=b.png',
        body: png(rgb: [0, 0, 0]),
        headers: {'Content-Type': 'image/png', 'Origin': 'http://evil.com'},
      );
      expect(status, 403);
      expect(app.store.listAssets(id), hasLength(1));
    });

    test('a trashed draft takes its images along', () async {
      final name = await _named(app, id, 'a.png', png());
      await app.call('DELETE', '/api/drafts/$id');
      final (status, _, _) = await _raw(
        app,
        'GET',
        '/api/drafts/$id/assets/$name',
      );
      expect(status, 404);
      final trash = Directory(p.join(app.root, 'data', 'trash'));
      final trashed = trash.listSync().single.path;
      expect(File(p.join(trashed, 'assets', name)).readAsBytesSync(), png());
    });

    test('an image as JSON, for a client that sends only text', () async {
      final path = '/api/drafts/$id/assets';
      final (status, out) = await app.call('POST', path, {
        'name': 'my pic.png',
        'data': base64.encode(png()),
      });
      expect(status, 200);
      final name = (out! as Map)['name'] as String;
      expect(name, startsWith('my-pic-'));
      expect((await _raw(app, 'GET', '$path/$name')).$3, png());
      for (final bad in <Object>[
        {'name': 'x.png'},
        {'name': 'x.png', 'data': '%'},
        {'name': 'x.png', 'data': 'abc'},
        {'name': 'x.png', 'data': 3},
        [1],
      ]) {
        final (code, answer) = await app.call('POST', path, bad);
        expect(code, 400, reason: '$bad');
        expect(answer, {'error': 'bad-image'}, reason: '$bad');
      }
      final (code, answer) = await _upload(
        app,
        id,
        'name=x.png',
        utf8.encode('{'),
        'application/json',
      );
      expect(code, 400);
      expect(answer, {'error': 'bad-image'});
      expect(app.store.listAssets(id), hasLength(1));
    });
  });

  group('staticFile', () {
    late String root;
    late String dist;
    late String locales;
    late Deps deps;

    String write(String folder, String name, String text) {
      File(p.join(folder, name))
        ..createSync(recursive: true)
        ..writeAsStringSync(text);
      return p.join(folder, name);
    }

    Deps over(String dist) {
      final store = Store(p.join(root, 'data'));
      return Deps(
        store: store,
        claude: FakeClaude(),
        gmail: FakeGmail(p.join(root, 'gmail.json')),
        dist: dist,
        locales: locales,
        build: 'b1',
      );
    }

    String? body(Deps deps, String path) {
      final found = staticFile(deps, path);
      return found == null ? null : utf8.decode(found.$1);
    }

    setUp(() {
      ownEnvironment();
      root = tempDir();
      dist = p.join(root, 'dist');
      locales = p.join(root, 'locales');
      write(dist, 'index.html', 'i __BUILD__');
      write(dist, p.join('d', 'index.html'), 'editor');
      write(dist, 'sw.js', 's __BUILD__');
      write(dist, 'app.js', 'a __BUILD__');
      write(dist, 'blob.bin', 'x');
      write(locales, 'en.json', '{}');
      write(root, 'secret.txt', 'secret');
      deps = over(dist);
    });

    test('pages, the build id and types', () {
      expect(body(deps, '/version'), '{"build": "b1"}');
      expect(body(deps, '/'), 'i b1');
      expect(body(deps, '/d/'), 'editor');
      expect(body(deps, '//sw.js'), 's b1');
      expect(body(deps, '/app.js'), 'a __BUILD__');
      expect(staticFile(deps, '/blob.bin')!.$2, 'application/octet-stream');
      expect(body(deps, '/locales/en.json'), '{}');
      expect(body(deps, '/locales/fr.json'), isNull);
      expect(body(deps, '/d'), isNull);
      expect(body(deps, '/nope'), isNull);
    });

    test('nothing leads out of the folders', () {
      Link(p.join(dist, 'out.txt')).createSync(p.join(root, 'secret.txt'));
      Link(p.join(dist, 'up')).createSync(root);
      Link(p.join(dist, 'gone')).createSync(p.join(root, 'no-such-file'));
      Link(p.join(locales, 'de.json')).createSync(p.join(root, 'secret.txt'));
      for (final path in [
        '/../secret.txt',
        '/d/../../secret.txt',
        '/index.html\u0000',
        '/out.txt',
        '/up/secret.txt',
        '/gone',
        '/locales/de.json',
        '/locales/../secret.json',
      ]) {
        expect(staticFile(deps, path), isNull, reason: path);
      }
    });

    test('a linked dist folder and a link inside it work', () {
      Link(p.join(dist, 'same.js')).createSync(p.join(dist, 'app.js'));
      final linked = p.join(root, 'current');
      Link(linked).createSync(dist);
      expect(body(over(linked), '/same.js'), 'a __BUILD__');
    });

    test('a file that cannot be read is not there', () {
      final path = write(dist, 'locked.txt', 'x');
      Process.runSync('chmod', ['000', path]);
      expect(staticFile(deps, '/locked.txt'), isNull);
    });
  });
}
