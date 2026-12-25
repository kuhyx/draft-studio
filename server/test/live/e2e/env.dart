/// One server and one browser per test file, like the Python `env` fixture.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'app_server.dart';
import 'browser.dart';
import 'build.dart';
import 'tab.dart';

export 'package:test/test.dart';

export 'app_server.dart';
export 'browser.dart';
export 'controls.dart';
export 'device.dart';
export 'tab.dart';

/// The words of the page in [tag]: what the semantics labels say.
Map<String, Object?> words(String tag) =>
    jsonDecode(File(p.join(repo, 'locales', '$tag.json')).readAsStringSync())
        as Map<String, Object?>;

/// The running app and the browser on it.
final class Env {
  /// Both, already started.
  new(this.server, this.browser);

  /// Starts both.
  static Future<Env> start({Map<String, String> extra = const {}}) async {
    final server = await AppServer.create(extra: extra);
    await server.start();
    return Env(server, await Browser.start());
  }

  /// The server.
  final AppServer server;

  /// The browser.
  final Browser browser;

  /// Its first tab.
  Tab get b => browser.page;

  /// The server's address.
  String get base => server.base;

  /// Fails on a page error or a request off 127.0.0.1, then ends both.
  Future<void> close() async {
    try {
      expect(browser.errors, isEmpty);
      expect(await browser.foreign(), isEmpty);
    } finally {
      await browser.close();
      await server.close();
    }
  }
}

/// Sets up one [Env] for the file; call it first in `main`.
Env Function() useEnv({Map<String, String> extra = const {}}) {
  Env? env;
  setUpAll(() async => env = await Env.start(extra: extra));
  tearDownAll(() async => await env?.close());
  return () => env!;
}
