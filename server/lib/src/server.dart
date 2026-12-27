/// Loopback HTTP server: the built web page plus the /api/* JSON routes.
///
/// Binds 127.0.0.1 only and checks Host and Origin, so another site in the
/// browser (DNS rebinding, a cross-origin POST) cannot drive Claude or read
/// drafts.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:draft_studio_server/src/api.dart';
import 'package:draft_studio_server/src/apiutil.dart';
import 'package:draft_studio_server/src/assets.dart';
import 'package:draft_studio_server/src/capture/routes.dart' as capture_routes;
import 'package:draft_studio_server/src/capture/service.dart';
import 'package:draft_studio_server/src/claude.dart';
import 'package:draft_studio_server/src/feed.dart' as feed;
import 'package:draft_studio_server/src/files.dart' as files;
import 'package:draft_studio_server/src/headguard.dart';
import 'package:draft_studio_server/src/heldjobs.dart' as heldjobs;
import 'package:draft_studio_server/src/jobapi.dart' as jobapi;
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/log.dart';
import 'package:draft_studio_server/src/loginapi.dart' as loginapi;
import 'package:draft_studio_server/src/loginwin.dart';
import 'package:draft_studio_server/src/mail.dart';
import 'package:draft_studio_server/src/opening.dart' as opening;
import 'package:draft_studio_server/src/phoneapi.dart' as phoneapi;
import 'package:draft_studio_server/src/proposalapi.dart' as proposalapi;
import 'package:draft_studio_server/src/resume.dart';
import 'package:draft_studio_server/src/shots.dart';
import 'package:draft_studio_server/src/storebase.dart';
import 'package:path/path.dart' as p;

/// The port of the live server.
const defaultPort = 8794;

final _draft = RegExp(r'^/api/drafts/([^/]+)(?:/([a-z]+))?$');
// The path is matched undecoded, so %2f never turns into a traversal.
final _assets = RegExp(r'^/api/drafts/([^/]+)/assets(?:/([^/]+))?$');
final _export = RegExp(r'^/api/drafts/([^/]+)/export\.pdf$');
final _login = RegExp(r'^/api/drafts/([^/]+)/held/([^/]+)/login$');
// What Python's urlsplit calls the netloc.
final _netloc = RegExp(r'^(?:[a-zA-Z][a-zA-Z0-9+.\-]*:)?//([^/?#]*)');

const _jsonType = 'application/json; charset=utf-8';

/// One listening server.
class Server extends Resumable {
  /// Serves [deps] on a bound server; use [makeServer].
  new(
    this.deps,
    this._socket,
    this._http, {
    CaptureService? captures,
    SpawnWindow? spawn,
  }) : captures = captures ?? CaptureService(deps.store) {
    logins = LoginWindows(
      deps.store.root,
      retryHeld,
      spawn: spawn ?? spawnLogin,
    );
    _http
      ..serverHeader = null
      ..defaultResponseHeaders.clear();
    _listening = _http.listen(
      (request) => unawaited(_handle(request)),
      // A request that never parsed has nobody to answer.
      onError: (Object e) => log.fine('bad request: $e'),
    );
  }

  @override
  final Deps deps;

  @override
  final CaptureService captures;

  @override
  late final LoginWindows logins;

  // Ours to close: `HttpServer.listenOn` leaves it open.
  final ServerSocket _socket;
  final HttpServer _http;
  late final StreamSubscription<HttpRequest> _listening;

  /// Where it listens.
  int get port => _http.port;

  /// Stops listening; requests in flight go on.
  Future<void> close({bool force = false}) async {
    await _http.close(force: force);
    await _socket.close();
    await _listening.cancel();
  }

  Future<void> _handle(HttpRequest request) async {
    try {
      await _dispatch(request);
    } on Object catch (e, stack) {
      // As Python: the fault is logged and the connection ends unanswered.
      // Only the network errors are a client that hung up; a failed disk write
      // or subprocess is an IOException too and must be seen.
      if (e is SocketException || e is HttpException) {
        log.fine('client went away mid-request: $e');
      } else {
        log.severe('request ${request.method} ${request.uri} failed', e, stack);
      }
      await _drop(request.response);
    }
  }

  Future<void> _drop(HttpResponse response) async {
    try {
      (await response.detachSocket(writeHeaders: false)).destroy();
    } on Object catch (e) {
      log.fine('could not drop a connection: $e');
    }
  }

  Future<void> _send(
    HttpRequest request,
    int status,
    List<int> body,
    String type, [
    Map<String, String> headers = const {},
  ]) async {
    final response = request.response
      ..statusCode = status
      ..contentLength = body.length;
    response.headers.set('Content-Type', type, preserveHeaderCase: true);
    for (final MapEntry(:key, :value) in {
      'Cache-Control': 'no-store',
      ...headers,
    }.entries) {
      if (key == 'Connection') {
        response.persistentConnection = false;
      } else {
        response.headers.set(key, value, preserveHeaderCase: true);
      }
    }
    if (response.persistentConnection) {
      response.add(body);
      await response.close();
    } else {
      await _refuse(response, body);
    }
  }

  // HttpResponse sends nothing while the request body is unread, so a refused
  // upload would hang: take the socket, answer, then throw away what comes.
  Future<void> _refuse(HttpResponse response, List<int> body) async {
    final socket = await response.detachSocket();
    socket.add(body);
    await socket.flush();
    await socket.close();
    unawaited(
      socket
          .drain<void>()
          .timeout(const Duration(seconds: 10))
          .catchError((Object e) => log.fine('refused upload: $e'))
          .whenComplete(socket.destroy),
    );
  }

  Future<void> _json(
    HttpRequest request,
    int status,
    Object? value, [
    Map<String, String> headers = const {},
  ]) => _send(request, status, utf8.encode(encode(value)), _jsonType, headers);

  // Both checks of who may call. Never widen them.
  bool _allowedHost(HttpRequest request) {
    final hosts = {'127.0.0.1:$port', 'localhost:$port'};
    // [GuardedServerSocket] turns disagreeing `Host` lines into a foreign one.
    if (!hosts.contains(request.headers['host']?.first)) return false;
    return (request.headers['origin'] ?? const []).every(
      (origin) => hosts.contains(_netloc.firstMatch(origin)?[1]),
    );
  }

  // The request body; `{}` when none was declared.
  Future<List<int>> _read(HttpRequest request) async {
    if (request.contentLength <= 0) return utf8.encode('{}');
    final bytes = BytesBuilder(copy: false);
    await request.forEach(bytes.add);
    return bytes.takeBytes();
  }

  Object? _parse(List<int> raw) {
    try {
      return jsonDecode(utf8.decode(raw));
    } on FormatException {
      throw ApiError(400, 'bad-json');
    }
  }

  Future<void> _dispatch(HttpRequest request) async {
    final method = request.method;
    if (!const ['GET', 'POST', 'PUT', 'DELETE'].contains(method)) {
      return await _send(
        request,
        501,
        const [],
        'text/html;charset=utf-8',
        closing,
      );
    }
    if (!_allowedHost(request)) {
      // The body (maybe an upload) stays unread: close so it cannot leak into
      // the next request.
      return await _json(request, 403, {'error': 'forbidden'}, closing);
    }
    try {
      await _routes(request, method, request.uri.path);
    } on ApiError catch (e) {
      await _json(request, e.status, e.body, e.headers);
    } on DraftNotFound {
      await _json(request, 404, {'error': 'not-found'});
    } on AssetNotFound {
      await _json(request, 404, {'error': 'not-found'});
    } on ClaudeError catch (e) {
      log.warning('claude failed: $e');
      await _json(request, 502, {'error': 'claude'});
    } on GmailError catch (e) {
      log.warning('gmail failed: $e');
      await _json(request, 502, {'error': 'gmail'});
    }
  }

  Future<void> _routes(HttpRequest request, String method, String path) async {
    final asset = _assets.firstMatch(path);
    if (asset != null) {
      return await _asset(request, method, asset[1]!, asset[2]);
    }
    // Routes like grant and deny never ask for their body: drain it anyway.
    final raw = await _read(request);
    Object? body() => _parse(raw);
    final api = Api(deps, captures);
    final get = method == 'GET';
    final post = method == 'POST';
    if (_export.firstMatch(path) case final pdf? when get) {
      final (bytes, disposition) = await api.exportPdf(pdf[1]!);
      return await _send(request, 200, bytes, 'application/pdf', {
        'Content-Disposition': disposition,
      });
    }
    if (_login.firstMatch(path) case final login? when post) {
      final (status, out) = await loginapi.handle(
        logins,
        api.shots(),
        login[1]!,
        login[2]!,
        body(),
      );
      return await _json(request, status, out);
    }
    if (capture_routes.matches(path)) {
      final (status, out) = await heldjobs.capture(api, method, path, body);
      return await (out is List<int>
          ? _send(request, status, out, 'image/png', files.assetHeaders)
          : _json(request, status, out));
    }
    if (jobapi.retryRoute.firstMatch(path) case final retry? when post) {
      final started = jobapi.retry(deps.jobs, api, retry[1]!);
      if (started == null) throw ApiError(404, 'not-found');
      unawaited(started);
      return await _json(request, 202, {'retry': true});
    }
    if (path == '/api/events' && get) {
      return await feed.stream(request.response, deps.store.feed);
    }
    if (path.startsWith('/api/')) {
      final out = await _api(api, method, path, body);
      return await _json(request, out is Held ? 202 : 200, out);
    }
    final found = get ? files.staticFile(deps, path) : null;
    if (found == null) throw ApiError(404, 'not-found');
    final (bytes, type) = found;
    return await _send(request, 200, bytes, type);
  }

  Future<Object?> _api(
    Api api,
    String method,
    String path,
    Object? Function() body,
  ) async {
    final store = deps.store;
    if (path == '/api/busy' && method == 'GET') return jobapi.busy(deps.jobs);
    if (path == '/api/locales' && method == 'GET') {
      return {'locales': _locales()};
    }
    if (path == '/api/drafts') {
      if (method == 'GET') return {'drafts': store.listDrafts()};
      if (method == 'POST') {
        return switch (body()) {
          {'kind': final String kind} when kind == 'mail' || kind == 'text' =>
            store.create(kind),
          _ => throw ApiError(400, 'bad-kind'),
        };
      }
    }
    if (path == '/api/open' && method == 'POST') {
      return opening.openDraft(store, body());
    }
    if (proposalapi.route.firstMatch(path) case final res?
        when method == 'POST') {
      return proposalapi.resolve(
        store,
        res[1]!,
        // Too long for an int: no proposal has that id, like Python's bignum.
        int.tryParse(res[2]!) ?? -1,
        res[3]!,
        body(),
      );
    }
    final match = _draft.firstMatch(path);
    if (match == null) throw ApiError(404, 'not-found');
    final id = match[1]!;
    final action = match[2];
    if (action == null) {
      if (method == 'GET') return store.get(id);
      if (method == 'PUT') return api.save(id, body());
      if (method == 'DELETE') return _delete(id);
    }
    if (method == 'GET' && action == 'held') return await api.listing(id);
    if (method == 'GET' && action == 'history') {
      return {'versions': store.history(id)};
    }
    if (method == 'POST') {
      final sent = body();
      if (sent is! Json) throw ApiError(400, 'bad-json');
      final handler = switch (action) {
        'brief' => api.brief,
        'intake' => api.intake,
        'ask' => api.ask,
        'propose' => api.propose,
        'held' => api.held,
        'restore' => (String id, Json b) async => api.restore(id, b),
        _ => null,
      };
      if (handler != null) {
        return await jobapi.route<Json>(deps.jobs, action!, id, sent, handler);
      }
      switch (action) {
        case 'gmail':
          return await api.gmail(id);
        // PUT and DELETE for a client that can only GET and POST (the phone's
        // relay).
        case 'save':
          return api.save(id, sent);
        case 'delete':
          return _delete(id);
        case 'approve' || 'unapprove':
          return api.approval_(id, action!, sent);
        // What the phone wrote while this PC was out of reach.
        case 'phone':
          return await phoneapi.land(api, id, sent);
      }
    }
    throw ApiError(404, 'not-found');
  }

  Json _delete(String id) {
    deps.store.delete(id);
    return {'ok': true};
  }

  List<String> _locales() {
    final folder = Directory(deps.locales);
    if (!folder.existsSync()) return [];
    return [
      for (final entry in folder.listSync())
        if (entry.path.endsWith('.json'))
          p.basenameWithoutExtension(entry.path),
    ]..sort();
  }

  // Image routes: list, raw-bytes upload, and serving one stored image.
  Future<void> _asset(
    HttpRequest request,
    String method,
    String id,
    String? name,
  ) async {
    final store = deps.store;
    if (name == null && method == 'GET') {
      return await _json(request, 200, {'assets': store.listAssets(id)});
    }
    if (name == null && method == 'POST') {
      return await _json(request, 200, await files.upload(store, id, request));
    }
    if (name != null && method == 'GET') {
      final (data, type) = store.asset(id, name);
      return await _send(request, 200, data, type, files.assetHeaders);
    }
    throw ApiError(404, 'not-found', close: true);
  }
}

/// A server bound to loopback only.
Future<Server> makeServer(
  Deps deps,
  int port, {
  CaptureService? captures,
  SpawnWindow? spawn,
}) async {
  final socket = GuardedServerSocket(
    await ServerSocket.bind(InternetAddress.loopbackIPv4, port),
  );
  return Server(
    deps,
    socket,
    HttpServer.listenOn(socket),
    captures: captures,
    spawn: spawn,
  );
}
