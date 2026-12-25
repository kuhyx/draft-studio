/// DevTools protocol session over one WebSocket: calls, fire-and-forget
/// sends, inline events.
///
/// Events are dispatched while a call waits for its answer, not queued: a
/// paused request (Fetch.requestPaused) must be answered before chromium can
/// finish the navigation or click the call is waiting on. A handler may make
/// its own call (arming a new target); answers are kept by id, so the outer
/// call still gets its own. Everything shares one deadline.
library;

import 'dart:async';
import 'dart:convert';

import 'package:draft_studio_server/src/capture/errors.dart';
import 'package:draft_studio_server/src/capture/wire.dart';
import 'package:draft_studio_server/src/clock.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/log.dart';

export 'package:draft_studio_server/src/capture/wire.dart';

/// What an event does; the session waits for it before it reads on.
typedef Handler = FutureOr<void> Function(Json message);

/// A span of [seconds], rounded up so that a wait never ends short.
Duration span(double seconds) =>
    Duration(microseconds: (seconds * Duration.microsecondsPerSecond).ceil());

double _seconds(Duration span) =>
    span.inMicroseconds / Duration.microsecondsPerSecond;

/// Browser-level connection; page commands pass `session` (flattened
/// sessions).
class Cdp {
  /// A session over [ws] that gives up at [deadline] on [clock].
  new(this.ws, {required this.deadline, this.clock = monotonic});

  /// The socket.
  final Wire ws;

  /// When everything gives up, in [clock] seconds.
  double deadline;

  /// Seconds that only go up.
  final double Function() clock;

  /// Who answers which event.
  final Map<String, Handler> handlers = {};
  int _id = 0;
  final Set<int> _waiting = {};
  final Map<int, Json> _answers = {};

  /// Call [handler] for every event named [method].
  void on(String method, Handler handler) => handlers[method] = handler;

  /// The time until the deadline; throws [CaptureTimeout] once it passed.
  Duration left() {
    final remaining = deadline - clock();
    if (remaining <= 0) throw CaptureTimeout();
    return span(remaining);
  }

  /// Send without waiting for the answer; returns the message id.
  int send(String method, {String? session, Json params = const {}}) {
    _id += 1;
    final message = <String, Object?>{
      'id': _id,
      'method': method,
      'params': params,
      if (session != null && session.isNotEmpty) 'sessionId': session,
    };
    try {
      ws.send(jsonEncode(message));
    } on Object catch (e) {
      throw ChromiumFailed('send $method: $e');
    }
    return _id;
  }

  /// Reads and dispatches one message if one arrives within [wait].
  Future<void> _next(Duration wait) async {
    final remaining = left();
    final Json message;
    try {
      final text = await ws.next(wait < remaining ? wait : remaining);
      if (text == null) return;
      message = switch (jsonDecode(text)) {
        final Json object => object,
        _ => throw const FormatException('not an object'),
      };
    } on TimeoutException {
      throw CaptureTimeout();
    } on Object catch (e) {
      throw ChromiumFailed('devtools: $e');
    }
    if (message.containsKey('id')) {
      final id = message['id'];
      if (id is int && _waiting.contains(id)) {
        _answers[id] = message;
      } else if (message.containsKey('error')) {
        log.fine('capture: devtools error for #$id: ${message['error']}');
      }
    } else if (handlers[message['method']] case final handler?) {
      await handler(message);
    }
  }

  /// Send and wait for the result, dispatching events meanwhile (handlers may
  /// call too).
  Future<Json> call(
    String method, {
    String? session,
    Json params = const {},
  }) async {
    final my = send(method, session: session, params: params);
    _waiting.add(my);
    final Json message;
    try {
      while (!_answers.containsKey(my)) {
        await _next(left());
      }
      message = _answers.remove(my)!;
    } finally {
      _waiting.remove(my);
    }
    if (message.containsKey('error')) {
      final error = message['error'];
      final said = error is Json ? error['message'] ?? error : error;
      throw ChromiumFailed('$method: $said');
    }
    return switch (message['result']) {
      final Json result => result,
      _ => <String, Object?>{},
    };
  }

  /// Dispatch events for [time] (capped by the deadline).
  Future<void> pump(Duration time) async {
    final until = clock() + _seconds(time);
    var wait = until - clock();
    while (wait > 0) {
      await _next(span(wait));
      wait = until - clock();
    }
  }

  /// Keep dispatching (the guard keeps refusing) until chromium closes the
  /// socket or [time] passes.
  ///
  /// A shutdown must not drop the connection first: Fetch interception ends
  /// with it, and whatever a page still had on its way would then be sent
  /// unguarded. Runs on its own deadline: a capture that timed out still shuts
  /// down guarded.
  Future<void> drain(Duration time) async {
    deadline = clock() + _seconds(time);
    try {
      while (true) {
        await _next(left());
      }
    } on CaptureError {
      // The end of it: chromium hung up or the time is over.
    }
  }

  /// Drop the socket.
  void close() => ws.close();
}
