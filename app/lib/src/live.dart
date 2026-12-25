import 'dart:async';
import 'dart:convert';

import 'package:draft_studio_app/src/browser.dart';

/// Tells which drafts changed on the server.
///
/// One tab per browser holds the event stream (a lock) and passes each id on
/// to the others: a stream per tab would take every connection the browser
/// allows per host, and saving would wait. When that tab closes, the lock
/// goes to another one.
class LiveFeed {
  /// Starts listening through [_browser].
  new(this._browser) {
    _line = _browser.line(_name);
    _hears = _line.heard.listen(_changes.add);
    unawaited(_browser.whileHeld(_name, _lead));
  }

  static const _name = 'draft-studio-feed';

  /// The id that stands for any draft: the stream (re)opened, so anything may
  /// have changed meanwhile.
  static const any = '*';

  final Browser _browser;
  final StreamController<String> _changes = StreamController.broadcast();
  final Completer<void> _end = Completer();
  late final TabLine _line;
  late final StreamSubscription<String> _hears;
  StreamSubscription<String?>? _events;

  /// The ids of changed drafts, or [any].
  Stream<String> get changes => _changes.stream;

  /// Changes that concern the draft [id].
  Stream<void> of(String id) =>
      changes.where((changed) => changed == id || changed == any);

  Future<void> _lead() {
    if (!_end.isCompleted) {
      _events = _browser.events('/api/events').listen((data) {
        final id = data == null ? any : _idIn(data);
        if (id == null) return;
        _changes.add(id);
        _line.say(id);
      });
    }
    return _end.future;
  }

  static String? _idIn(String data) {
    try {
      return switch (jsonDecode(data)) {
        {'id': final String id} => id,
        _ => null,
      };
    } on FormatException {
      return null;
    }
  }

  /// Stops listening and lets another tab lead.
  Future<void> close() async {
    if (!_end.isCompleted) _end.complete();
    await _events?.cancel();
    await _hears.cancel();
    await _changes.close();
  }
}
