/// The ends of `server.dart`, `api.dart` and `resume.dart` that no ordinary
/// request reaches.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:draft_studio_server/src/api.dart';
import 'package:draft_studio_server/src/capture/service.dart';
import 'package:draft_studio_server/src/claude_fake.dart';
import 'package:draft_studio_server/src/env.dart';
import 'package:draft_studio_server/src/gmail.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/log.dart';
import 'package:draft_studio_server/src/loginwin.dart';
import 'package:draft_studio_server/src/resume.dart';
import 'package:draft_studio_server/src/server.dart';
import 'package:draft_studio_server/src/store.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/app.dart';
import 'support/held_rig.dart';
import 'support/imgdata.dart';
import 'support/temp.dart';

final class _NoSocket extends Stream<Socket> implements ServerSocket {
  @override
  StreamSubscription<Socket> listen(
    void Function(Socket)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => const Stream<Socket>.empty().listen(onData);

  @override
  Never noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// An HTTP server that hands out what the test puts in.
final class _Http extends Stream<HttpRequest> implements HttpServer {
  final requests = StreamController<HttpRequest>();

  @override
  String? serverHeader;

  @override
  int get port => 0;

  @override
  HttpHeaders get defaultResponseHeaders => _Headers();

  @override
  StreamSubscription<HttpRequest> listen(
    void Function(HttpRequest)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => requests.stream.listen(onData, onError: onError);

  @override
  Never noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

final class _Headers implements HttpHeaders {
  @override
  void clear() {}

  @override
  Never noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// A request whose client is gone, and whose answer is half sent.
final class _Gone implements HttpRequest {
  @override
  String get method => 'GET';

  @override
  Uri get uri => Uri(path: '/');

  @override
  HttpHeaders get headers => throw const SocketException('reset');

  @override
  HttpResponse get response => _Sent();

  @override
  Never noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

final class _Sent implements HttpResponse {
  @override
  Future<Socket> detachSocket({bool writeHeaders = true}) =>
      throw StateError('Headers already sent');

  @override
  Never noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// The server's side of a restart, with a login window of the test's.
final class _Restarted extends Resumable {
  _Restarted(Store store, Future<void> Function() retried)
    : deps = Deps(
        store: store,
        claude: FakeClaude(),
        gmail: FakeGmail(p.join(store.root, 'gmail-fake.json')),
        dist: store.root,
        locales: store.root,
        build: 'b',
      ),
      captures = CaptureService(store) {
    logins = LoginWindows(
      store.root,
      (draftId, hold) => retried(),
      spawn: (origin, dataDir, unit) => fail('no window in a test'),
      unitWindow: (unit) => _Closed(),
    );
  }

  @override
  final Deps deps;

  @override
  final CaptureService captures;

  @override
  late final LoginWindows logins;
}

final class _Closed implements Window {
  @override
  Future<int?> poll() async => 0;

  @override
  Future<int> wait() async => 0;
}

List<String> _logged() {
  final lines = <String>[];
  // The quiet lines are below the default level.
  final level = Logger.root.level;
  Logger.root.level = Level.ALL;
  final listening = log.onRecord.listen((r) => lines.add(r.message));
  addTearDown(() {
    Logger.root.level = level;
    return listening.cancel();
  });
  return lines;
}

String _chromium(String script) {
  final path = p.join(tempDir(), 'chromium');
  File(path).writeAsStringSync('#!/bin/sh\n$script\n');
  Process.runSync('chmod', ['+x', path]);
  return path;
}

Future<String> _make(App app, String kind, Json fields) async {
  final (_, made) = await app.call('POST', '/api/drafts', {'kind': kind});
  final id = (made! as Json)['id']! as String;
  await app.call('PUT', '/api/drafts/$id', {...fields, 'phase': 'editing'});
  return id;
}

void main() {
  test('a bad request and a gone client are only noted', () async {
    ownEnvironment();
    final lines = _logged();
    final app = await startApp();
    final http = _Http();
    Server(app.server.deps, _NoSocket(), http);
    http.requests
      ..addError(const HttpException('garbage'))
      ..add(_Gone());
    await pumpEventQueue();
    expect(lines, [
      contains('bad request'),
      contains('client went away'),
      contains('could not drop a connection'),
    ]);
  });

  test('the event stream opens', () async {
    final app = await startApp();
    final response = await app.open('GET', '/api/events');
    expect(response.headers.contentType?.mimeType, 'text/event-stream');
    final first = await utf8.decoder.bind(response).first;
    expect(first, startsWith('retry: 1000'));
  });

  test('the shot of a permission request is a picture', () async {
    final app = await startApp(
      launcher: FakeLauncher(() => ShotPage(['Zapisz'], effects: effects)),
    );
    final id = await _make(app, 'text', {'brief': url, 'text': url});
    final (status, out) = await app.call('POST', '/api/drafts/$id/capture', {
      'url': url,
      'name': 'a',
      'steps': [
        {
          'click': {'text': 'Zapisz'},
        },
        {
          'shot': {'name': 'saved'},
        },
      ],
    });
    expect(status, 409, reason: '$out');
    final card = (out! as Json)['request']! as Json;
    final shot = await app.open('GET', card['shot']! as String);
    expect(shot.statusCode, 200);
    expect(shot.headers.value('content-type'), 'image/png');
    final bytes = await shot.expand((chunk) => chunk).toList();
    expect(bytes.take(4), [0x89, 0x50, 0x4E, 0x47]);
  });

  test('an approved draft is exported as a PDF', () async {
    final app = await startApp();
    environment['DRAFT_STUDIO_CHROMIUM'] = _chromium(
      r'for a; do case "$a" in --print-to-pdf=*) out="${a#*=}";; esac; done; '
      r'''echo '%PDF-1.7' > "$out"''',
    );
    final id = await _make(app, 'mail', {'subject': 'Zoł'});
    final text = '![](assets/${app.store.addAsset(id, 'a.png', png())})';
    await app.call('PUT', '/api/drafts/$id', {'text': text});
    await app.call('POST', '/api/drafts/$id/approve', {'text': text});
    final response = await app.open('GET', '/api/drafts/$id/export.pdf');
    expect(response.statusCode, 200);
    expect(response.headers.value('content-type'), 'application/pdf');
    expect(
      response.headers.value('content-disposition'),
      contains('filename="Zol.pdf"'),
    );
    expect(await utf8.decodeStream(response), startsWith('%PDF-'));

    environment['DRAFT_STUDIO_CHROMIUM'] = p.join(tempDir(), 'none');
    final (status, out) = await app.call('GET', '/api/drafts/$id/export.pdf');
    expect(
      [status, out],
      [
        503,
        {'error': 'no-chromium'},
      ],
    );
    expect((await app.call('GET', '/api/drafts/zzzzzzzz/export.pdf')).$1, 404);
    final post = await app.call(
      'POST',
      '/api/drafts/zzzzzzzz/export.pdf',
      <String, Object?>{},
    );
    expect(post.$1, 404);
  });

  test('a proposal counts the intake answers as his words', () async {
    final app = await startApp();
    final id = await _make(app, 'text', {'text': 'one two'});
    app.store.updateMeta(id, {
      'intake': [
        {'q': 'where?', 'a': 'here'},
      ],
    });
    final (status, _) = await app.call('POST', '/api/drafts/$id/propose', {
      'text': 'one two',
      'from': 0,
      'to': 3,
      'instruction': 'shout',
    });
    expect(status, 200);
  });

  test('a held sweep that cannot read the drafts is logged', () async {
    ownEnvironment();
    final lines = _logged();
    final store = Store(p.join(tempDir(), 'data'));
    final restarted = _Restarted(store, () async {});
    Directory(p.join(store.root, 'drafts')).deleteSync(recursive: true);
    await restarted.resumeHeld().wait;
    expect(lines, ['held sweep failed']);
  });

  test('a login window whose record stays is logged', () async {
    ownEnvironment();
    final lines = _logged();
    final store = Store(p.join(tempDir(), 'data'));
    write(store.root, const Record('d', 'h', 'https://x', 'u', 1));
    addTearDown(() => Process.runSync('chmod', ['u+w', store.root]));
    await _Restarted(store, () async {
      Process.runSync('chmod', ['u-w', store.root]);
    }).resumeLogin();
    expect(lines, ['the login window was lost']);
  });
}
