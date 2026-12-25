/// What the runner needs from a browser tab ([Page]) and the real one over
/// CDP ([BrowserPage]): navigate, click or type under the guard, outline,
/// screenshot.
///
/// What may leave chromium, and which writes are still on their way, is
/// guard.dart. A wait ends only once the tab loaded, no write is pending and no
/// request paused for `settle`. Which tab is driven, and following the tab a
/// click opens, is tabs.dart; the logged-out tab of a fresh shot is
/// fresh.dart.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:draft_studio_server/src/capture/aim.dart';
import 'package:draft_studio_server/src/capture/cdp.dart';
import 'package:draft_studio_server/src/capture/device.dart';
import 'package:draft_studio_server/src/capture/errors.dart';
import 'package:draft_studio_server/src/capture/fresh.dart';
import 'package:draft_studio_server/src/capture/guard.dart';
import 'package:draft_studio_server/src/capture/marks.dart';
import 'package:draft_studio_server/src/capture/policy.dart';
import 'package:draft_studio_server/src/capture/script.dart';
import 'package:draft_studio_server/src/capture/tabs.dart';
import 'package:draft_studio_server/src/capture/volatile.dart';
import 'package:draft_studio_server/src/json.dart';

/// The method of a blocked request that stands for a form submission.
const submit = 'SUBMIT';

/// A browser tab, as the runner sees it.
abstract interface class Page {
  /// Navigate and wait for the load.
  Future<void> goto(String url);

  /// Run on [device] (device.dart: "desktop", "phone") from now on, fresh tabs
  /// included.
  Future<void> emulate(String device);

  /// The current URL.
  Future<String> url();

  /// A visible password input is on screen.
  Future<bool> hasPassword();

  /// Wait up to [time] for a login-looking page to turn into another (a
  /// client-side redirect).
  Future<bool> leavesLogin(Duration time);

  /// Visible elements [aim] matches (deduplicated to their clickable element),
  /// see aim.dart.
  Future<List<Target>> find(Aim aim);

  /// How many visible elements show [text] (an aim's `within` needs exactly
  /// one).
  Future<int> anchors(String text);

  /// What surrounds each target, so an ambiguous-target error says where the
  /// matches are.
  Future<List<String>> around(List<Target> targets);

  /// Drive a new tab in a new incognito context for [body]; the session tab is
  /// untouched.
  Future<T> fresh<T>(Future<T> Function() body);

  /// Labels of the visible clickable elements, so a no-target error can say
  /// what is there.
  Future<List<String>> labels();

  /// [text] is visible now (no waiting).
  Future<bool> seen(String text);

  /// True once [text] is visible, false at the step timeout.
  Future<bool> waitFor(String text);

  /// Click it and settle; returns what was blocked: (method, url) or
  /// ([submit], action).
  Future<List<Request>> click(
    Target target, {
    required bool allowSubmit,
    required List<Request> allowed,
  });

  /// Type [text] into it and settle; returns what was blocked, as [click].
  Future<List<Request>> type(
    Target target,
    String text, {
    required List<Request> allowed,
  });

  /// The last click's refused preflights, each with the write it announced.
  Map<Request, String> announced();

  /// Outline plus arrow; false when the element is gone.
  Future<bool> highlight(Target target);

  /// Each mark's outline or circle, arrow and label; false when an element is
  /// gone.
  Future<bool> mark(List<(Target, Mark)> marks);

  /// Remove the overlay.
  Future<void> clear();

  /// PNG of the viewport.
  Future<Uint8List> screenshot();
}

/// The driven tab (`tabs.session`), which a clean click moves to the tab it
/// opened.
class BrowserPage implements Page {
  /// Drives [tabs] over [cdp] under [guard].
  new(
    this.cdp,
    this.tabs,
    this.guard,
    this.clock, {
    this.settle = const Duration(milliseconds: 500),
    this.stepTimeout = const Duration(seconds: 10),
  });

  /// The DevTools session.
  final Cdp cdp;

  /// The open tabs.
  final Tabs tabs;

  /// What may leave.
  final Guard guard;

  /// Seconds that only go up.
  final double Function() clock;

  /// How long nothing may happen before a page counts as quiet.
  final Duration settle;

  /// The longest a step waits.
  final Duration stepTimeout;

  static const _tick = Duration(milliseconds: 100);

  /// Flattened session id of the driven tab.
  String get session => tabs.session;

  double _since(double start) => clock() - start;

  bool _over(double start, Duration time) =>
      _since(start) >= time.inMicroseconds / Duration.microsecondsPerSecond;

  /// Evaluate on [on] (default: the driven tab) after (re)installing the
  /// helper. Page exceptions are [ChromiumFailed].
  Future<Object?> js(String expr, {String? on}) async {
    final out = await cdp.call(
      'Runtime.evaluate',
      session: on ?? session,
      params: {
        'expression': '$script;\n$expr',
        'returnByValue': true,
        'awaitPromise': true,
      },
    );
    if (out.containsKey('exceptionDetails')) {
      final said = jsonEncode(out['exceptionDetails']);
      final cut = said.length > 300 ? said.substring(0, 300) : said;
      throw ChromiumFailed('page script: $cut');
    }
    final result = out['result'];
    return result is Json ? result['value'] : null;
  }

  Future<bool> _yes(String expr) async => switch (await js(expr)) {
    null || false || 0 || '' => false,
    final List<Object?> list => list.isNotEmpty,
    final Map<Object?, Object?> map => map.isNotEmpty,
    _ => true,
  };

  Future<List<Object?>> _list(String expr, {String? on}) async =>
      switch (await js(expr, on: on)) {
        final List<Object?> list => list,
        _ => const [],
      };

  /// Until the tab loaded, no write is pending and no request paused for
  /// [settle] (or the tab closed, or the step timeout).
  Future<void> _waitQuiet([String? other]) async {
    final watched = other ?? session;
    final start = clock();
    while (tabs.pages.containsValue(watched) && !_over(start, stepTimeout)) {
      bool ready;
      try {
        ready = await js('document.readyState', on: other) == 'complete';
      } on ChromiumFailed {
        ready = false; // mid-navigation: the old context is gone
      }
      if (ready && guard.pending.isEmpty && _over(guard.last, settle)) break;
      await cdp.pump(_tick);
    }
  }

  @override
  Future<void> goto(String url) async {
    final res = await cdp.call(
      'Page.navigate',
      session: session,
      params: {'url': url},
    );
    if (res['errorText'] case final String error when error.isNotEmpty) {
      throw ChromiumFailed('navigate $url: $error');
    }
    await _waitQuiet();
    await tabs.closeOthers();
  }

  @override
  Future<void> emulate(String device) => tabs.emulate(devices[device]!);

  @override
  Future<String> url() async => '${await js('location.href')}';

  @override
  Future<bool> hasPassword() => _yes('__ds.hasPassword()');

  /// True once the tab is no login page, false at [time].
  ///
  /// Looks at once and every 0.1 s of event dispatch after, so a page that
  /// never was a login page costs nothing and a real login page costs the
  /// whole window.
  @override
  Future<bool> leavesLogin(Duration time) async {
    final start = clock();
    while (true) {
      try {
        if (!isLoginPage(await url(), await hasPassword())) return true;
      } on ChromiumFailed {
        // Mid-navigation: the old context is gone.
      }
      if (_over(start, time)) return false;
      await cdp.pump(_tick);
    }
  }

  @override
  Future<List<Target>> find(Aim aim) async => [
    for (final raw in await _list('__ds.aim(${jsonEncode(aim.js())})'))
      Target.fromJs(raw! as Json),
  ];

  @override
  Future<int> anchors(String text) async =>
      (await js('__ds.anchors(${jsonEncode(text)})'))! as int;

  @override
  Future<List<String>> around(List<Target> targets) async => [
    for (final t in targets) '${await js('__ds.around(${t.ref})')}',
  ];

  @override
  Future<T> fresh<T>(Future<T> Function() body) => freshTab(cdp, tabs, body);

  @override
  Future<List<String>> labels() async => [
    for (final label in await _list('__ds.labels()')) '$label',
  ];

  @override
  Future<bool> seen(String text) => _yes('__ds.seen(${jsonEncode(text)})');

  @override
  Future<bool> waitFor(String text) async {
    final start = clock();
    while (!await seen(text)) {
      if (_over(start, stepTimeout)) return false;
      await cdp.pump(_tick);
    }
    return true;
  }

  /// A real mouse click at the hit-tested centre, watched by the guard until
  /// quiet.
  ///
  /// A tab the click opened is watched too (its load-time requests and form
  /// submits count as this click's). Nothing refused: the capture follows it.
  /// Something refused: it is closed and the clicked tab stays driven, so the
  /// refusal's shot outlines the target kuhy is asked about.
  @override
  Future<List<Request>> click(
    Target target, {
    required bool allowSubmit,
    required List<Request> allowed,
  }) async {
    final point = await js('__ds.point(${target.ref})');
    if (point is! Json || point['hit'] != true) throw Covered(target.text);
    final x = point['x'];
    final y = point['y'];
    Future<void> mouse(String type, Json more) => cdp.call(
      'Input.dispatchMouseEvent',
      session: session,
      params: {'type': type, 'x': x, 'y': y, ...more},
    );
    return await _watched(
      () async {
        await mouse('mouseMoved', const {});
        for (final kind in const ['mousePressed', 'mouseReleased']) {
          await mouse(kind, const {'button': 'left', 'clickCount': 1});
        }
      },
      allowSubmit: allowSubmit,
      allowed: allowed,
    );
  }

  /// Focus the field, select what is in it, insert [text] as real input:
  /// watched like a click.
  ///
  /// Form submission stays blocked (a type step never submits); what the typing
  /// sends (a search box's suggestions) goes through the guard as a click's
  /// requests do.
  @override
  Future<List<Request>> type(
    Target target,
    String text, {
    required List<Request> allowed,
  }) async {
    if (!await _yes('__ds.focus(${target.ref})')) throw Covered(target.text);
    return await _watched(
      () => cdp.call(
        'Input.insertText',
        session: session,
        params: {'text': text},
      ),
      allowSubmit: false,
      allowed: allowed,
    );
  }

  /// Runs [act] (input events) under the guard until quiet; the requests and
  /// submits it had refused.
  Future<List<Request>> _watched(
    Future<void> Function() act, {
    required bool allowSubmit,
    required List<Request> allowed,
  }) async {
    await js('__ds.allow = ${jsonEncode(allowSubmit)}');
    final before = tabs.pages.keys.toSet();
    final clicked = session;
    guard.begin(allowed);
    await act();
    guard.last = clock();
    await _waitQuiet();
    if (tabs.openedSince(before) case final opened?) {
      await _waitQuiet(tabs.pages[opened]);
    }
    // It may have closed itself meanwhile.
    final opened = tabs.openedSince(before);
    final live = tabs.pages.values.toSet();
    final submits = <Object?>[];
    for (final tab in [clicked, if (opened != null) tabs.pages[opened]!]) {
      if (live.contains(tab)) {
        submits.addAll(await _list('__ds.takeSubmits()', on: tab));
      }
    }
    if (live.contains(clicked)) {
      await js('__ds.allow = false', on: clicked);
    }
    final blocked = [
      ...guard.end(),
      for (final action in submits) (submit, '$action'),
    ];
    if (opened != null && blocked.isEmpty) await tabs.follow(opened);
    await tabs.closeOthers();
    return blocked;
  }

  @override
  Map<Request, String> announced() => Map.of(guard.announces);

  @override
  Future<bool> highlight(Target target) =>
      _yes('__ds.highlight(${target.ref})');

  @override
  Future<bool> mark(List<(Target, Mark)> marks) async {
    final drawn = [
      for (final (t, m) in marks)
        {'ref': t.ref, 'label': m.label, 'shape': m.shape},
    ];
    return await _yes('__ds.mark(${jsonEncode(drawn)})');
  }

  @override
  Future<void> clear() => js('__ds.clear()');

  @override
  Future<Uint8List> screenshot() async {
    final out = await cdp.call(
      'Page.captureScreenshot',
      session: session,
      params: {'format': 'png'},
    );
    return base64Decode(out['data']! as String);
  }
}
