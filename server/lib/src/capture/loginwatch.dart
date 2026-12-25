/// Watches the headed login window and closes it once kuhy is logged in, so
/// nobody has to.
///
/// The window is never guarded or paused: kuhy's own tabs and form posts must
/// run untouched. Over the browser-level DevTools connection this only reads
/// each page's URL, `readyState` and whether a password field shows (the
/// capture's own test, `policy.isLoginPage`).
///
/// Logged in = a login page was seen (on any origin: SSO sites count), and now
/// every page is off login pages while one page of the hold's origin has loaded
/// and stays there for [settleS]. A site that never showed a login page needs
/// [unseenS] instead: the profile still holds the login, or the login page came
/// and went between two polls. A first render that only has not shown its form
/// yet is not a login, hence the long grace.
///
/// The window then closes through `Browser.close`, so the cookies reach disk,
/// after the session cookies were saved to the jar. [timeoutS] closes it the
/// same way. A window kuhy closes by hand ends the watch ("closed"); its
/// cookies were last saved by a poll.
library;

import 'dart:convert';

import 'package:draft_studio_server/src/capture/cdp.dart';
import 'package:draft_studio_server/src/capture/cookiejar.dart';
import 'package:draft_studio_server/src/capture/errors.dart' as errors;
import 'package:draft_studio_server/src/capture/policy.dart' as policy;
import 'package:draft_studio_server/src/clock.dart';

/// Seconds between two polls.
const pollS = 0.5;

/// Seconds off the login page after one was seen.
const settleS = 2.0;

/// Seconds off the login page when none was seen.
const unseenS = 12.0;

/// Seconds the window may stay open.
const timeoutS = 600.0;

/// Seconds between two saves of the cookies.
const saveEveryS = 3.0;

/// Seconds one DevTools call may take.
const callS = 5.0;

/// The page's URL, readiness and visible password field, as JSON.
const stateJs = '''
(() => {
  const shown = (e) => {
    const r = e.getBoundingClientRect(), cs = getComputedStyle(e);
    return !!r.width && !!r.height && cs.visibility !== 'hidden' && cs.display !== 'none'
      && Number(cs.opacity) > 0;
  };
  return JSON.stringify({
    url: location.href,
    ready: document.readyState === 'complete',
    password: [...document.querySelectorAll('input[type=password]')].some(shown),
  });
})()''';

/// What one tab's main frame shows.
final class View {
  /// A tab at [url].
  const new(this.url, {required this.ready, required this.password});

  /// Its address.
  final String url;

  /// It has loaded.
  final bool ready;

  /// A password field shows.
  final bool password;

  /// The capture would call this page a login page.
  bool get login => policy.isLoginPage(url, password);
}

/// [run] ends when the window is closed (by us or by kuhy): "logged-in",
/// "timeout" or "closed".
class LoginWatch {
  /// Watches over [cdp] for a login to [origin], saving cookies to [jar] while
  /// [alive].
  new(
    this.cdp,
    this.origin,
    this.jar, {
    required this.alive,
    this.clock = monotonic,
    this.sleep = Future<void>.delayed,
    this.settle = settleS,
    this.unseen = unseenS,
    this.timeout = timeoutS,
    this.seenLogin = false,
  });

  /// The browser-level connection.
  final Cdp cdp;

  /// The origin being logged into.
  final String origin;

  /// Where the session cookies are kept.
  final CookieJar jar;

  /// The window still runs.
  final bool Function() alive;

  /// Seconds that only go up.
  final double Function() clock;

  /// Waits.
  final Future<void> Function(Duration) sleep;

  /// See [settleS].
  final double settle;

  /// See [unseenS].
  final double unseen;

  /// See [timeoutS].
  final double timeout;

  /// Opened on a login URL: a submit that beats the first poll still counts as
  /// having seen it.
  final bool seenLogin;

  final Map<String, String> _sessions = {};

  /// One tab's state; null while its page cannot be asked (navigating, gone).
  Future<View?> _view(String target) async {
    try {
      var session = _sessions[target];
      if (session == null) {
        final reply = await cdp.call(
          'Target.attachToTarget',
          params: {'targetId': target, 'flatten': true},
        );
        final id = reply['sessionId'];
        if (id is! String) return null;
        session = _sessions[target] = id;
      }
      final out = await cdp.call(
        'Runtime.evaluate',
        session: session,
        params: {'expression': stateJs, 'returnByValue': true},
      );
      // The session stays when this fails: a tab between two documents answers
      // again next poll.
      if (out['result'] case {'value': final String value}) {
        if (jsonDecode(value) case {
          'url': final String url,
          'ready': final bool ready,
          'password': final bool password,
        }) {
          return View(url, ready: ready, password: password);
        }
      }
      return null;
    } on errors.ChromiumFailed {
      return null;
    } on FormatException {
      return null;
    }
  }

  /// Every open tab that answered.
  Future<List<View>> views() async {
    final infos = (await cdp.call('Target.getTargets'))['targetInfos'];
    final pages = [
      for (final info in infos! as List<Object?>)
        if (info case {'type': 'page', 'targetId': final String id}) id,
    ];
    _sessions.removeWhere((target, _) => !pages.contains(target));
    final found = <View>[];
    for (final page in pages) {
      final view = await _view(page);
      if (view != null) found.add(view);
    }
    return found;
  }

  Future<void> _save() async {
    try {
      cdp.deadline = clock() + callS;
      await jar.save(cdp);
    } on errors.CaptureError {
      // Saved again at the next poll, or the window is gone.
    }
  }

  /// Cookies saved first; then a clean browser close, so the profile is
  /// flushed.
  Future<void> _close() async {
    await _save();
    try {
      cdp.send('Browser.close');
    } on errors.CaptureError {
      // It is closing on its own.
    }
  }

  /// Off every login page, with a loaded page of the hold's origin.
  bool _offLogin(List<View> views) =>
      !views.any((v) => v.login) &&
      views.any((v) => v.ready && policy.origin(v.url) == origin);

  /// Polls until the window is closed or the login is done.
  Future<String> run() async {
    final start = clock();
    var seen = seenLogin;
    double? since;
    var saved = start;
    while (alive()) {
      final now = clock();
      if (now - start >= timeout) {
        await _close();
        return 'timeout';
      }
      cdp.deadline = now + callS;
      var shown = <View>[];
      try {
        shown = await views();
      } on errors.CaptureError {
        // The connection is gone; the process follows.
      }
      seen = seen || shown.any((v) => v.login);
      if (_offLogin(shown)) {
        final from = since ??= now;
        if (now - from >= (seen ? settle : unseen)) {
          await _close();
          return 'logged-in';
        }
      } else {
        since = null;
      }
      if (now - saved >= saveEveryS) {
        saved = now;
        await _save();
      }
      await sleep(Duration(microseconds: (pollS * 1e6).round()));
    }
    return 'closed';
  }
}
