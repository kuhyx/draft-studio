/// One tab under test: scripts, waits, console errors and requests.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:draft_studio_server/src/capture/cdp.dart';
import 'package:draft_studio_server/src/clock.dart';
import 'package:draft_studio_server/src/json.dart';

import 'build.dart';
import 'dom.dart';

/// Seconds one DevTools call may take.
const _callS = 30.0;

/// One page of a browser.
class Tab {
  /// The tab [target] behind [cdp]; call [setUp] next.
  new(this.cdp, this.target);

  /// Its own DevTools session.
  final Cdp cdp;

  /// Its DevTools target id.
  final String target;

  /// Uncaught exceptions and `console.error` calls.
  final List<String> errors = [];

  /// Every URL the tab asked for.
  final List<String> requests = [];

  /// Switches the domains on and installs the semantics probe.
  Future<void> setUp() async {
    Json params(Json message) => message['params']! as Json;
    cdp
      ..on('Runtime.exceptionThrown', (m) {
        errors.add(jsonEncode(params(m)['exceptionDetails']));
      })
      ..on('Runtime.consoleAPICalled', (m) {
        if (params(m)['type'] == 'error') {
          errors.add(jsonEncode(params(m)['args']));
        }
      })
      ..on('Network.requestWillBeSent', (m) {
        requests.add((params(m)['request']! as Json)['url']! as String);
      });
    for (final domain in ['Runtime', 'Page', 'Network', 'DOM']) {
      await call('$domain.enable');
    }
    await call('Page.addScriptToEvaluateOnNewDocument', {
      'source': semanticsProbe,
    });
    // A slow machine on demand: DS_CPU_THROTTLE=6 runs the page six times
    // slower.
    final throttle = Platform.environment['DS_CPU_THROTTLE'];
    if (throttle != null) {
      await call('Emulation.setCPUThrottlingRate', {
        'rate': double.parse(throttle),
      });
    }
  }

  /// One DevTools command.
  Future<Json> call(String method, [Json params = const {}]) {
    cdp.deadline = monotonic() + _callS;
    return cdp.call(method, params: params);
  }

  /// The value of [expression], a promise awaited.
  Future<Object?> js(String expression) async {
    final out = await call('Runtime.evaluate', {
      'expression': expression,
      'awaitPromise': true,
      'returnByValue': true,
    });
    if (out['exceptionDetails'] != null) {
      throw StateError('js failed: $expression: ${out['exceptionDetails']}');
    }
    return (out['result']! as Json)['value'];
  }

  /// Polls [expression] until it is truthy and returns it.
  Future<Object?> wait(
    String expression, {
    double timeout = 10,
    String? what,
  }) async {
    final deadline = monotonic() + timeout;
    Object? last;
    while (monotonic() < deadline) {
      try {
        last = await js(expression);
      } on Object catch (e) {
        // The page is mid-navigation: try again.
        last = e;
      }
      final falsy =
          last == null ||
          last == false ||
          last == 0 ||
          last == '' ||
          last is Exception ||
          last is Error;
      if (!falsy) return last;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    await screenshot('timeout');
    throw StateError('timeout waiting for ${what ?? expression} (last: $last)');
  }

  /// Opens [url] and waits until the page said it is ready.
  Future<void> goto(String url, {double timeout = 30}) async {
    await js('window.__oldPage = true');
    await call('Page.navigate', {'url': url});
    await ready(timeout: timeout);
  }

  /// Waits for a new document with `body[data-ready]`.
  Future<void> ready({double timeout = 30}) => wait(
    "!window.__oldPage && document.body?.dataset.ready === '1'",
    timeout: timeout,
    what: 'ready flag',
  );

  /// Reloads and waits for ready.
  Future<void> reload() async {
    await js('window.__oldPage = true');
    await call('Page.reload');
    await ready();
  }

  /// Makes this the visible tab.
  Future<void> front() => call('Page.bringToFront');

  /// A PNG under `$DS_SHOTS` (else the scratch root's `shots`).
  Future<String> screenshot(String name) async {
    final folder = Platform.environment['DS_SHOTS'] ?? '$scratchRoot/shots';
    Directory(folder).createSync(recursive: true);
    final shot = await call('Page.captureScreenshot', {'format': 'png'});
    final path = '$folder/$name-${now()}.png';
    File(path).writeAsBytesSync(base64Decode(shot['data']! as String));
    return path;
  }

  /// Requests that did not stay on 127.0.0.1. Ends the events still queued.
  Future<List<String>> foreign() async {
    await js('1');
    final own = RegExp(r'^(https?://127\.0\.0\.1[:/]|data:|blob:|about:)');
    return [
      for (final url in requests)
        if (!own.hasMatch(url)) url,
    ];
  }
}
