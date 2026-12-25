import 'dart:async';
import 'dart:math';

import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/browser.dart';
import 'package:draft_studio_app/src/build_watch.dart';
import 'package:draft_studio_app/src/live.dart';
import 'package:draft_studio_app/src/tab_copies.dart';

/// One open draft on this page: its session, and what keeps it in step with
/// the server, the other tabs and the browser's store.
class Desk {
  new _(
    this._browser,
    this._api,
    this._live,
    this._watch,
    this.id,
    this._copies,
  ) : session = DraftSession(
        seed: DraftSeed.listed(id: id, isMail: false),
        copies: _copies,
        saveAfter: const Duration(milliseconds: 400),
      );

  /// Opens the draft [id] from this browser's copy, if a dead tab left one.
  static Future<Desk> open({
    required String id,
    required Browser browser,
    required DraftApi api,
    required LiveFeed live,
    required BuildWatch watch,
    Random? random,
  }) async {
    final owner = (random ?? Random.secure()).nextInt(1 << 30);
    final copies = await TabCopies.open(
      browser,
      place: DraftSeed.listed(id: id, isMail: false).place,
      owner: owner.toRadixString(16),
    );
    return Desk._(browser, api, live, watch, id, copies);
  }

  final Browser _browser;
  final DraftApi _api;
  final LiveFeed _live;
  final BuildWatch _watch;
  final TabCopies _copies;

  /// The draft's id.
  final String id;

  /// The draft itself.
  final DraftSession session;

  /// Asking what is held starts at one second and slows down to 15.
  static const _slowest = Duration(seconds: 15);

  /// How long to wait before the server is tried again.
  static const retryAfter = Duration(seconds: 2);

  final List<StreamSubscription<void>> _hears = [];
  Timer? _ask;
  Timer? _retry;
  Duration _pause = const Duration(seconds: 1);
  bool _closed = false;

  /// Reaches the server, merges what dead tabs left, and stays in step.
  Future<void> connect() async {
    _watch.keep = keep;
    _hears
      ..add(_live.of(id).listen((_) => unawaited(_changed())))
      ..add(_browser.leaving.listen((_) => unawaited(keep())))
      ..add(_browser.shown.listen((_) => unawaited(_resume())));
    session.addListener(_follow);
    session.held.addListener(_follow);
    await session.connect(_api);
    if (_closed) return;
    if (_copies.orphans.isNotEmpty) {
      await session.absorb(_copies.orphans);
      _copies.forget();
    }
    _follow();
  }

  /// Sends unsaved edits now.
  Future<void> keep() => session.sync();

  Future<void> _changed() async {
    _pause = const Duration(seconds: 1);
    await session.sync();
    if (!_closed) await session.held.look(_api, id);
  }

  /// Asks for the held answers again right away: something was decided.
  void poke() {
    _pause = const Duration(seconds: 1);
    _ask?.cancel();
    _ask = null;
    _follow();
  }

  /// Only an answer that did not fail can still change by itself.
  bool get _waiting => session.held.list.any((held) => held.failed.isEmpty);

  /// The page is looked at again: asks at once, and fast again.
  Future<void> _resume() async {
    if (!_waiting) return;
    _pause = const Duration(seconds: 1);
    _ask?.cancel();
    _ask = null;
    await session.held.look(_api, id);
    if (!_closed) _follow();
  }

  void _follow() {
    if (_closed) return;
    if (session.status == DraftStatus.offline) {
      _retry ??= Timer(retryAfter, () {
        _retry = null;
        unawaited(session.sync());
      });
    }
    if (!_waiting) return;
    _ask ??= Timer(_pause, () async {
      // A page nobody sees waits until it is shown.
      if (_browser.hidden) return _ask = null;
      final next = _pause * 2;
      _pause = next > _slowest ? _slowest : next;
      await session.held.look(_api, id);
      _ask = null;
      _follow();
    });
  }

  /// Saves and closes the draft.
  Future<void> close() async {
    _closed = true;
    _watch.keep = null;
    _ask?.cancel();
    _retry?.cancel();
    for (final heard in _hears) {
      await heard.cancel();
    }
    session.removeListener(_follow);
    session.held.removeListener(_follow);
    await session.sync();
    _copies.close(clean: !session.isDirty);
    session.dispose();
  }
}
