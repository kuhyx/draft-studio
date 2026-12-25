import 'dart:convert';
import 'dart:io';

import 'package:draft_studio_app/src/app.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'fake_browser.dart';

/// Answers a request, or null to let the next one try.
typedef Answer = Object? Function(http.Request request);

/// The page's server: the real locale files, one build, and [answers] by
/// path. An answer is JSON, or a ready `http.Response`.
class PageServer {
  PageServer([Map<String, Answer>? answers]) : answers = answers ?? {};

  final Map<String, Answer> answers;

  /// Each request as `GET /path`.
  final List<String> calls = [];

  /// A request waits for what this gives for its path.
  Future<void>? Function(String path)? hold;

  /// With true nothing answers.
  bool dead = false;

  late final http.Client client = MockClient((request) async {
    final path = request.url.path;
    calls.add('${request.method} $path');
    await hold?.call(path);
    if (dead) throw http.ClientException('no server');
    final answer = answers[path]?.call(request) ?? _page(path);
    if (answer is http.Response) return answer;
    return http.Response.bytes(
      utf8.encode(jsonEncode(answer ?? {'error': 'not-found'})),
      answer == null ? 404 : 200,
    );
  });

  static Object? _page(String path) => switch (path) {
    '/version' => {'build': 'one'},
    '/api/locales' => {
      'locales': ['en', 'pl'],
    },
    '/api/drafts' => {'drafts': <Object?>[]},
    '/locales/en.json' ||
    '/locales/pl.json' => jsonDecode(File('..$path').readAsStringSync()),
    _ => null,
  };
}

/// Shows the whole page in a window of [size], at the address [at].
Future<void> pumpPage(
  WidgetTester tester, {
  required FakeBrowser browser,
  required PageServer server,
  Size size = const Size(1280, 800),
  String at = '/',
  Future<void>? Function(String path)? hold,
}) async {
  server.hold = hold ?? server.hold;
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.defaultRouteNameTestValue = at;
  addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
  await tester.pumpWidget(
    DraftStudioApp(browser: browser, client: server.client),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 10));
  await tester.pump(const Duration(milliseconds: 10));
}
