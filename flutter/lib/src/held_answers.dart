/// The answers of Claude that wait for the owner.
library;

import 'dart:async';

import 'package:draft_studio/src/draft_api.dart';
import 'package:draft_studio/src/draft_session.dart';
import 'package:draft_studio/src/held.dart';
import 'package:draft_studio/src/models.dart';
import 'package:draft_studio/src/notice.dart';
import 'package:flutter/foundation.dart';

/// Knows what waits in a draft, and passes on what the owner decides.
class HeldAnswers extends ChangeNotifier {
  /// Creates it for a session, which says when to [follow].
  new(this._session);

  final DraftSession _session;
  final Set<String> _running = {};
  final Map<String, String> _logins = {};
  final Map<String, String> _refused = {};
  final Map<String, Future<Uint8List?>> _shots = {};
  List<HeldAnswer> _list = const [];
  DraftApi? _api;
  Future<void>? _looking;
  bool _again = false;
  bool _closed = false;

  /// Hears what became of an answer that waits no longer.
  ValueChanged<DraftNotice>? onNews;

  /// What waits, oldest first.
  List<HeldAnswer> get list => _list;

  /// Whether the decision about the request or the answer [id] is on its way.
  bool isRunning(String id) => _running.contains(id);

  /// Whether a window for [origin] is open on the PC, as far as is known.
  bool isLoggingIn(HeldAnswer answer, String origin) =>
      _logins['${answer.id} $origin'] == _waitsOn(answer);

  /// Changes when a login, a retry or a decision moved [answer].
  static String _waitsOn(HeldAnswer answer) => [
    for (final request in answer.requests) request.id,
    ...answer.logins,
    answer.isBusy,
    answer.tries,
    ...answer.failed,
  ].join('\n');

  /// The server's code for refusing the last decision about [id]; null when
  /// it did not.
  String? refusalOf(String id) => _refused[id];

  /// Done when the list says all that is known.
  Future<void> get settled => _looking ?? Future.value();

  /// Looks at what waits, if [now] says that anything does.
  Future<void> follow(DraftApi api, DraftState now) async {
    if (now.holds.isNotEmpty) return await look(api, now.id);
    if (_list.isNotEmpty) _show(const []);
  }

  /// Asks what waits. This goes past the session's queue: the server answers
  /// only when no screenshot runs, and his text must not wait for that.
  Future<void> look(DraftApi api, String id) {
    _api = api;
    _again = true;
    return _looking ??= _look(api, id).whenComplete(() => _looking = null);
  }

  Future<void> _look(DraftApi api, String id) async {
    try {
      while (_again && !_closed) {
        _again = false;
        final (:held, :released) = await api.held(id);
        // The listing before this one knows where a released answer was to go.
        final before = _list;
        _show(held);
        if (released.isEmpty) continue;
        await api.collect(id, [for (final one in released) one.id]);
        await _session.sync();
        for (final one in released) {
          final was = before.where((was) => was.id == one.id).firstOrNull;
          if ((one.signal, was) case (final kind?, final was?)) {
            // One with no place was the first text: all of it is marked.
            _session.signals.pulse(
              kind,
              was.span ?? (0, _session.body.text.length),
            );
          }
          onNews?.call(switch (one.outcome) {
            Outcome.dropped => DraftNotice.dropped,
            Outcome.partial => DraftNotice.shotMissing,
            _ => DraftNotice.landed,
          });
        }
      }
    } on Exception {
      // The next look for news asks again.
    }
  }

  void _show(List<HeldAnswer> list) {
    _list = list;
    _tell();
  }

  void _tell() {
    if (!_closed) notifyListeners();
  }

  /// The page as [request] found it; null when the server has no picture.
  Future<Uint8List?> shot(HeldRequest request) =>
      _shots[request.id] ??= Future.microtask(() => _fetch(request.id));

  Future<Uint8List?> _fetch(String request) async {
    try {
      return await _api!.shot(request);
    } on DraftApiException {
      return null;
    } on Exception {
      unawaited(_shots.remove(request));
      rethrow;
    }
  }

  /// Passes on the owner's [picks]: one for each write of [request], or a
  /// single one for all of it.
  Future<DraftNotice?> decide(HeldRequest request, List<bool> picks) => _act(
    request.id,
    (api, _) => picks.contains(true)
        ? api.grant(
            request.id,
            only: picks.contains(false)
                ? [
                    for (final (index, write) in request.writes.indexed)
                      if (picks[index]) write.pair,
                  ]
                : null,
          )
        : api.deny(request.id),
    isLeft: () => _list.any(
      (answer) => answer.requests.any((other) => other.id == request.id),
    ),
  );

  /// Takes the screenshots of [answer] again.
  Future<DraftNotice?> retry(HeldAnswer answer) =>
      _actOn(answer, (api, id) => api.retryHeld(id, answer.id));

  /// Lets go of [answer], whose screenshots all failed.
  Future<DraftNotice?> dismiss(HeldAnswer answer) =>
      _actOn(answer, (api, id) => api.collect(id, [answer.id]));

  /// Opens a window on the PC where the owner logs in to [origin].
  Future<DraftNotice?> login(HeldAnswer answer, String origin) =>
      _actOn(answer, (api, id) async {
        await api.login(id, answer.id, origin);
        _logins['${answer.id} $origin'] = _waitsOn(answer);
      }, done: DraftNotice.loginOpen);

  Future<DraftNotice?> _actOn(
    HeldAnswer answer,
    Future<void> Function(DraftApi api, String id) task, {
    DraftNotice? done,
  }) => _act(
    answer.id,
    task,
    isLeft: () => _list.any((other) => other.id == answer.id),
    done: done,
  );

  /// Does [task], then looks what waits now. A refusal does not matter when
  /// what it was about waits no longer: he decided on the PC, or the page
  /// asked for the next thing.
  Future<DraftNotice?> _act(
    String key,
    Future<void> Function(DraftApi api, String id) task, {
    required bool Function() isLeft,
    DraftNotice? done,
  }) async {
    _running.add(key);
    _refused.remove(key);
    _tell();
    final notice = await _session.work(DraftJob.load, (api, id) async {
      String? refusal;
      try {
        await task(api, id);
      } on DraftApiException catch (error) {
        refusal = _refused[key] = error.code;
      } finally {
        await look(api, id);
      }
      if (refusal == null) return done;
      return isLeft() ? DraftNotice.fromCode(refusal) : null;
    });
    _running.remove(key);
    _tell();
    return notice;
  }

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }
}
