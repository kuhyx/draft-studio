/// Real headless chromium against a loopback test site that counts every
/// non-GET it receives.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:draft_studio_server/src/capture/browser.dart';
import 'package:draft_studio_server/src/capture/service.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/store.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// The test site, from the package root (`dart test` runs there).
final String siteDir = p.absolute('test/live/capture/site');

/// Seconds per chromium run, as the service's own deadline.
const captureTimeout = 40.0;

/// What an /already/ shares page is served as once /api/switch ran: the owner
/// view keeps the side menu every real panel page shows.
const ownerView = {
  '/already/shares.html': '/already/owner.html',
  '/already/menu-shares.html': '/already/menu-owner.html',
};

const _types = {
  '.html': 'text/html',
  '.js': 'text/javascript',
  '.css': 'text/css',
  '.png': 'image/png',
  '.json': 'application/json',
};

/// The test site and its cross-origin API, on free loopback ports.
class Site {
  new _(this._http, this._api)
    : base = 'http://127.0.0.1:${_http.port}',
      api = 'http://127.0.0.1:${_api.port}' {
    _http.defaultResponseHeaders.clear();
    _api.defaultResponseHeaders.clear();
    _http.listen((r) => unawaited(_guarded(r, _site)));
    _api.listen((r) => unawaited(_guarded(r, _cross)));
  }

  /// Starts both servers.
  static Future<Site> start() async => Site._(
    await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
  );

  final HttpServer _http;
  final HttpServer _api;

  /// The site's origin.
  final String base;

  /// A second loopback origin: pages reach it cross-origin (CORS).
  final String api;

  /// How often each write (and beacon GET) arrived.
  final Map<String, int> writes = {};

  /// Server-side "logged in as the owner" (/api/switch), kept for the run.
  bool switched = false;

  /// Set by a test: a write waits here (a capture cut in flight).
  Completer<void>? gate;

  /// How often [key] arrived.
  int count(String key) => writes[key] ?? 0;

  void _count(String key) => writes[key] = count(key) + 1;

  /// Stops both servers.
  Future<void> close() async {
    gate?.complete();
    await _http.close(force: true);
    await _api.close(force: true);
  }

  /// A browser may go away in the middle of a reply: that fails no test.
  Future<void> _guarded(
    HttpRequest request,
    Future<void> Function(HttpRequest) handle,
  ) async {
    try {
      await handle(request);
    } on IOException catch (_) {}
  }

  Future<void> _reply(
    HttpRequest request,
    int status, [
    List<int> body = const [],
    Map<String, String> headers = const {},
  ]) async {
    final response = request.response..statusCode = status;
    headers.forEach(response.headers.set);
    final path = request.uri.toString();
    if (path.startsWith('/already/') || path == '/') {
      response.headers.set('Cache-Control', 'no-store');
    }
    response
      ..contentLength = body.length
      ..add(body);
    await response.close();
  }

  bool _loggedIn(HttpRequest request) =>
      request.cookies.any((c) => c.name == 'sid' && c.value == 'ok');

  Future<void> _site(HttpRequest request) async {
    final path = request.uri.toString();
    final method = request.method;
    if (method == 'GET' || method == 'HEAD') return await _get(request);
    await request.drain<void>();
    const session = {'Set-Cookie': 'sid=ok; Path=/; HttpOnly'};
    if (method == 'POST' && path == '/spa/api/login') {
      _count('POST /spa/api/login');
      return await _reply(request, 200, const [], session);
    }
    // The "log in as" of /already/shares.html.
    if (method == 'POST' && path.startsWith('/api/switch')) switched = true;
    // A session-only cookie: chromium drops it on exit.
    if (method == 'POST' && path == '/auth/login') {
      _count('POST /auth/login');
      return await _reply(request, 303, const [], {
        ...session,
        'Location': '/auth/home',
      });
    }
    _count('$method $path');
    await gate?.future.timeout(const Duration(seconds: 30), onTimeout: () {});
    return await _reply(request, 200, utf8.encode('{}'), {
      'Content-Type': 'application/json',
    });
  }

  Future<void> _get(HttpRequest request) async {
    var path = request.uri.toString();
    if (path == '/auth/home') {
      final ok = _loggedIn(request);
      return await _reply(
        request,
        ok ? 200 : 302,
        utf8.encode(ok ? '<h1>Konto</h1>' : ''),
        {'Location': '/auth/login.html', 'Content-Type': 'text/html'},
      );
    }
    // The single-page panel asks who is logged in.
    if (path == '/spa/api/me') {
      return await _reply(request, _loggedIn(request) ? 200 : 401);
    }
    if (switched) path = ownerView[path] ?? path;
    // The switched owner's root is the dashboard.
    if (switched && path == '/') {
      return await _reply(request, 302, const [], {
        'Location': '/walk/dashboard.html',
      });
    }
    // Every route of the panel is its one page.
    if (path.startsWith('/spa/') && !path.startsWith('/spa/api/')) {
      path = '/spa/index.html';
    }
    if (path.startsWith('/beacon/')) {
      _count('GET $path');
      return await _reply(request, 204);
    }
    var file = p.normalize(p.join(siteDir, '.${Uri.parse(path).path}'));
    if (!p.isWithin(siteDir, file) && file != siteDir) {
      return await _reply(request, 404);
    }
    if (FileSystemEntity.isDirectorySync(file)) {
      file = p.join(file, 'index.html');
    }
    if (!File(file).existsSync()) return await _reply(request, 404);
    return await _reply(request, 200, File(file).readAsBytesSync(), {
      'Content-Type': _types[p.extension(file)] ?? 'application/octet-stream',
    });
  }

  /// The cross-origin JSON API: answers preflights, counts everything.
  Future<void> _cross(HttpRequest request) async {
    _count('API ${request.method} ${request.uri}');
    await request.drain<void>();
    final preflight = request.method == 'OPTIONS';
    await _reply(
      request,
      preflight ? 204 : 200,
      utf8.encode(preflight ? '' : '{"count": 7}'),
      {
        'Access-Control-Allow-Origin': '*',
        'Access-Control-Allow-Headers': '*',
        'Access-Control-Allow-Methods': 'GET, HEAD, POST, PUT, DELETE',
        'Content-Type': 'application/json',
      },
    );
  }
}

/// A site shared by one test file.
Site Function() useSite() {
  late Site site;
  setUpAll(() async => site = await Site.start());
  tearDownAll(() => site.close());
  return () => site;
}

/// The chromium of the run: `$DS_CHROMIUM`, else the first that starts.
String findChromium() {
  final explicit = Platform.environment['DS_CHROMIUM'];
  if (explicit != null && explicit.isNotEmpty) return explicit;
  for (final path in ['/usr/bin/chromium', '/usr/bin/google-chrome-stable']) {
    try {
      if (Process.runSync(path, ['--version']).exitCode == 0) return path;
    } on ProcessException catch (_) {}
  }
  throw StateError('no working chromium');
}

/// A store, a capture service on its own profile, and a text draft.
class Rig {
  /// Everything under [tmp].
  factory(String tmp) {
    final store = Store(p.join(tmp, 'data'));
    final profile = p.join(tmp, 'data', 'capture-profile');
    final service = CaptureService(
      store,
      launcher: Chromium(
        profile,
        binary: findChromium(),
        timeout: captureTimeout,
      ),
    );
    final draft = store.create('text')['id']! as String;
    return Rig._(store, service, draft, profile);
  }

  new _(this.store, this.service, this.draft, this.profile);

  /// The drafts.
  final Store store;

  /// The service under test.
  final CaptureService service;

  /// The draft captured into.
  final String draft;

  /// The chromium profile.
  final String profile;
}

/// A rig on a temp folder that goes away with the test.
Rig newRig() {
  final tmp = Directory.systemTemp.createTempSync('ds-capture-');
  addTearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException catch (_) {}
  });
  return Rig(tmp.path);
}

/// Where the PNGs a test saw are kept, for a human to look at.
final String keepDir =
    Platform.environment['DS_CAPTURE_SHOTS'] ??
    p.join(
      Platform.environment['HOME']!,
      'data/claude-scratch/ds-capture/shots-dart',
    );

/// The draft's asset [name], kept in [keepDir] too.
Uint8List asset(Rig rig, Object? name) {
  final (data, _) = rig.store.asset(rig.draft, name! as String);
  Directory(keepDir).createSync(recursive: true);
  File(p.join(keepDir, name as String)).writeAsBytesSync(data);
  return data;
}

/// The permission request in a `needs-permission` reply.
Json requestOf(Json body) => body['request']! as Json;
