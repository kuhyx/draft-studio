/// The login window run as the server's detached command runs it, headless,
/// with a test playing kuhy over DevTools.
library;

import 'dart:async';
import 'dart:io';

import 'package:draft_studio_server/src/capture/browser.dart' show readEndpoint;
import 'package:draft_studio_server/src/capture/cdp.dart';
import 'package:draft_studio_server/src/capture/login.dart';
import 'package:draft_studio_server/src/capture/loginwatch.dart';
import 'package:draft_studio_server/src/capture/wire.dart' as wire;
import 'package:draft_studio_server/src/clock.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:test/test.dart';

import 'support.dart';

const _ready =
    "document.readyState === 'complete' && "
    "!!document.querySelector('input[type=password]')";

/// Submits the plain login form.
const submit = "document.querySelector('form').submit()";

/// Submits the single-page panel's login form.
const spaSubmit = "document.querySelector('form').requestSubmit()";

/// One login window on a path of the site.
class Window {
  /// Opens it on the rig's profile. `settle`, `unseen` and `timeout` tune
  /// the watch; null keeps its own.
  new(
    Site site,
    Rig rig, {
    String path = '/auth/login.html',
    double? settle,
    double? unseen,
    double? timeout,
  }) : profile = rig.profile {
    final flags = ['--headless=new'];
    outcome = openWindow(
      '${site.base}$path',
      profile,
      findChromium(),
      extra: flags,
      start: (argv) async {
        final process = await Process.start(argv.first, argv.sublist(1));
        unawaited(process.stdout.drain<void>());
        unawaited(process.stderr.drain<void>());
        _process = process;
        // The stale port file of an earlier run is gone by now.
        _launched.complete();
        return process;
      },
      watch: (process, profile, url) => watchWindow(
        process,
        profile,
        url,
        settle: settle ?? settleS,
        unseen: unseen ?? unseenS,
        timeout: timeout ?? timeoutS,
      ),
    );
    addTearDown(() async {
      _process?.kill(ProcessSignal.sigkill);
      await outcome.timeout(const Duration(seconds: 10));
    });
  }

  /// The chromium profile.
  final String profile;

  /// How the watch ended.
  late final Future<String> outcome;

  final _launched = Completer<void>();
  Process? _process;

  Future<Cdp> _connect() async {
    await _launched.future.timeout(const Duration(seconds: 10));
    final deadline = monotonic() + 20;
    String? url;
    while ((url = readEndpoint(profile)) == null) {
      expect(monotonic(), lessThan(deadline), reason: 'no DevTools port');
      await _nap(50);
    }
    final ws = await wire.connect(url!, const Duration(seconds: 5));
    return Cdp(ws, deadline: monotonic() + 20);
  }

  /// Runs [expression] in the window's tab, once its login form has loaded.
  Future<Object?> kuhy(String expression) async {
    final cdp = await _connect();
    try {
      final deadline = monotonic() + 20;
      while (true) {
        final targets = await cdp.call('Target.getTargets');
        final pages = [
          for (final t in targets['targetInfos']! as List)
            if ((t as Json)['type'] == 'page') t,
        ];
        if (pages.isNotEmpty) {
          final session = await cdp.call(
            'Target.attachToTarget',
            params: {'targetId': pages.first['targetId'], 'flatten': true},
          );
          Future<Json> evaluate(String expr) async {
            final out = await cdp.call(
              'Runtime.evaluate',
              session: session['sessionId']! as String,
              params: {'expression': expr, 'returnByValue': true},
            );
            return out['result']! as Json;
          }

          if ((await evaluate(_ready))['value'] == true) {
            return (await evaluate(expression))['value'];
          }
        }
        expect(monotonic(), lessThan(deadline), reason: 'form never loaded');
        await _nap(100);
      }
    } finally {
      cdp.close();
    }
  }

  /// What kuhy does with the window's close button.
  Future<void> closeByHand() async {
    final cdp = await _connect();
    cdp
      ..send('Browser.close')
      ..close();
  }

  /// The outcome, once the window is gone.
  Future<String> finished() => outcome.timeout(const Duration(seconds: 30));
}

Future<void> _nap(int ms) => Future<void>.delayed(Duration(milliseconds: ms));
