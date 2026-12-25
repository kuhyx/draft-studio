// Fakes for capture tests: a browser tab whose elements are visible texts, and
// a scripted CDP link.
import 'dart:async';
import 'dart:typed_data';

import 'package:draft_studio_server/src/capture/aim.dart';
import 'package:draft_studio_server/src/capture/cdp.dart';
import 'package:draft_studio_server/src/capture/marks.dart';
import 'package:draft_studio_server/src/capture/page.dart';
import 'package:draft_studio_server/src/capture/policy.dart';
import 'package:draft_studio_server/src/capture/volatile.dart';
import 'package:draft_studio_server/src/json.dart';

/// Elements are visible texts; [effects] maps a clicked text to what the click
/// would send.
///
/// `scopes[anchor]` lists the elements in the scope of that `within` anchor
/// (aim.dart); a text starting with "btn:" is an icon-only button (found by
/// role, no text of its own). [fields] maps a text to "field" or "secret" (a
/// password input); `effects['type:<text>']` is what typing sends.
class FakePage implements Page {
  new(
    this.texts, {
    Map<String, List<Request>>? effects,
    Map<String, List<String>>? scopes,
    Map<String, String>? redirects,
    Map<String, String>? late,
    Map<String, (List<String>, Map<String, List<String>>)>? pages,
  }) : effects = effects ?? {},
       scopes = scopes ?? {},
       redirects = redirects ?? {},
       late = late ?? {},
       pages = pages ?? {};

  List<String> texts;
  // url -> (texts, scopes) the page shows once it is opened
  Map<String, (List<String>, Map<String, List<String>>)> pages;
  Map<String, String> redirects; // sends a logged-in session elsewhere
  Map<String, String> late; // moves on client-side, after the load
  Map<String, List<Request>> effects;
  Map<String, List<String>> scopes;
  Map<String, int> anchorCount = {};
  String where = '';
  bool password = false;
  List<List<Object?>> calls = [];
  bool highlightOk = true;
  Map<Request, String> announce = {}; // blocked preflight -> announced write
  Map<String, String> fields = {};

  @override
  Future<void> goto(String url) async {
    where = redirects[url] ?? url;
    calls.add(['goto', url]);
    if (pages[where] case (final shown, final within)?) {
      texts = shown;
      scopes = within;
    }
  }

  @override
  Future<void> emulate(String device) async => calls.add(['emulate', device]);

  @override
  Future<String> url() async => where;

  @override
  Future<bool> hasPassword() async => password;

  @override
  Future<bool> leavesLogin(Duration time) async {
    calls.add(['settle', time]);
    if (late[where] case final next?) {
      where = next;
      password = false;
    }
    return !isLoginPage(where, password);
  }

  @override
  Future<List<Target>> find(Aim aim) async {
    final within = aim.within;
    final pool = within != null && within.isNotEmpty
        ? scopes[within] ?? const <String>[]
        : texts;
    final byRole = aim.role?.isNotEmpty ?? false;
    var hits = [
      for (final t in pool)
        if (byRole ? t.startsWith('btn:') : t == aim.text) t,
    ];
    if (aim.nth case final nth? when nth != 0) {
      final index = nth > 0 ? nth - 1 : hits.length + nth;
      hits = index >= 0 && index < hits.length ? [hits[index]] : [];
    }
    return [for (final (i, t) in hits.indexed) _target(i, t)];
  }

  Target _target(int ref, String text) => switch (fields[text]) {
    null => Target(ref: ref, tag: 'button', text: text),
    final kind => Target(
      ref: ref,
      tag: 'input',
      text: text,
      field: true,
      secret: kind == 'secret',
    ),
  };

  @override
  Future<int> anchors(String text) async =>
      anchorCount[text] ?? (scopes.containsKey(text) ? 1 : 0);

  @override
  Future<List<String>> around(List<Target> targets) async => [
    for (final t in targets) 'near ${t.text}',
  ];

  @override
  Future<T> fresh<T>(Future<T> Function() body) async {
    calls.add(['fresh']);
    final saved = where;
    try {
      return await body();
    } finally {
      where = saved;
      calls.add(['unfresh']);
    }
  }

  @override
  Future<List<String>> labels() async => texts.take(2).toList();

  @override
  Future<bool> seen(String text) async => texts.contains(text);

  @override
  Future<bool> waitFor(String text) async => texts.contains(text);

  @override
  Future<List<Request>> click(
    Target target, {
    required bool allowSubmit,
    required List<Request> allowed,
  }) async {
    calls.add([
      'click',
      target.text,
      allowSubmit,
      [...allowed],
    ]);
    final blocked = [
      for (final r in effects[target.text] ?? const <Request>[])
        if (!allowed.contains(r) && !(r.$1 == submit && allowSubmit)) r,
    ];
    if (target.text == 'Login') password = true;
    return blocked;
  }

  @override
  Future<List<Request>> type(
    Target target,
    String text, {
    required List<Request> allowed,
  }) async {
    calls.add([
      'type',
      target.text,
      text,
      [...allowed],
    ]);
    return [
      for (final r in effects['type:$text'] ?? const <Request>[])
        if (!allowed.contains(r)) r,
    ];
  }

  @override
  Map<Request, String> announced() => {...announce};

  @override
  Future<bool> highlight(Target target) async {
    calls.add(['highlight', target.text]);
    return highlightOk;
  }

  @override
  Future<bool> mark(List<(Target, Mark)> marks) async {
    calls.add([
      'mark',
      [
        for (final (t, m) in marks) [t.text, m.label, m.shape],
      ],
    ]);
    return highlightOk;
  }

  @override
  Future<void> clear() async => calls.add(['clear']);

  @override
  Future<Uint8List> screenshot() async {
    calls.add(['shot']);
    return Uint8List.fromList([0x89, 0x50, 0x4E, 0x47]);
  }
}

/// A socket nothing uses: [FakeCdp] answers by itself.
class NoWire implements Wire {
  @override
  void send(String text) => throw StateError('no wire');

  @override
  Future<String?> next(Duration wait) => throw StateError('no wire');

  @override
  void close() {}
}

/// Records sends; `answers[method]` is a value or a `Function(Json params)` for
/// call() results.
class FakeCdp extends Cdp {
  new() : super(NoWire(), deadline: double.infinity);

  /// [method, session, params] of every message.
  final List<List<Object?>> sent = [];
  final Map<String, Object?> answers = {};
  double now = 0;
  final List<FutureOr<void> Function()> onPump = [];

  @override
  double Function() get clock =>
      () => now;

  @override
  int send(String method, {String? session, Json params = const {}}) {
    sent.add([method, session, params]);
    return sent.length;
  }

  @override
  Future<Json> call(
    String method, {
    String? session,
    Json params = const {},
  }) async {
    send(method, session: session, params: params);
    var answer = answers[method] ?? <String, Object?>{};
    if (answer is Object? Function(Json)) answer = answer(params)!;
    if (answer is Exception) throw answer;
    return answer as Json;
  }

  @override
  Future<void> pump(Duration time) async {
    now += time.inMicroseconds / Duration.microsecondsPerSecond;
    if (onPump.isNotEmpty) await onPump.removeAt(0)();
  }

  List<String> methods() => [for (final m in sent) m[0]! as String];
}

/// A Fetch.requestPaused event (`request.headers` / `networkId` only when
/// given, as for a bare request).
Json paused(
  String method,
  String url, {
  String rid = 'r1',
  String session = 's1',
  Map<String, String>? headers,
  String? network,
}) => <String, Object?>{
  'sessionId': session,
  'params': <String, Object?>{
    'requestId': rid,
    'request': <String, Object?>{
      'method': method,
      'url': url,
      'headers': ?(headers == null ? null : <String, Object?>{...headers}),
    },
    'networkId': ?network,
  },
};

/// A Network.requestWillBeSent event: the renderer started a request (it pauses
/// later).
Json willSend(
  String method,
  String url,
  String network, {
  String session = 's1',
}) => <String, Object?>{
  'sessionId': session,
  'params': <String, Object?>{
    'requestId': network,
    'request': <String, Object?>{'method': method, 'url': url},
  },
};

/// The call after the idempotent install prefix.
String exprKey(Json params) => '${params['expression']}'.split(';\n').last;
