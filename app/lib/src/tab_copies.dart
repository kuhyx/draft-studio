import 'dart:async';
import 'dart:convert';

import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/browser.dart';

/// Keeps this tab's copy of one draft in the browser, so a reload, a crash, a
/// killed browser or a dead server loses no edit.
///
/// Each tab writes under its own name and holds a lock of that name while it
/// lives. A copy whose lock is free belongs to a dead tab: the next tab that
/// opens the draft takes it over.
class TabCopies implements CopyStore {
  new _(this._browser, this._draft, this._owner)
    : _place = DraftSeed.listed(id: _draft, isMail: false).place;

  static const _lockPrefix = 'draft-studio-tab-';
  static const _takePrefix = 'draft-studio-take-';

  final Browser _browser;
  final String _draft;
  final String _owner;
  final String _place;

  /// The copy the page opens with, from the tab that died last.
  String? _taken;

  /// What this tab keeps; null before its first copy.
  String? _copy;

  /// Tabs whose copies go with the next write that lands: theirs is in it.
  final Set<String> _drop = {};
  List<_Copy> _dead = const [];

  final Completer<void> _end = Completer();

  /// Copies of other dead tabs, oldest first: `DraftSession.absorb` merges
  /// them, then [forget] removes them.
  List<String> get orphans => [for (final copy in _dead) copy.text];

  /// Opens the store of the draft [draft] for the tab [owner].
  static Future<TabCopies> open(
    Browser browser, {
    required String draft,
    required String owner,
  }) async {
    final store = TabCopies._(browser, draft, owner);
    // Of two tabs that open the draft at once, one takes what is left there.
    await browser.whileHeld('$_takePrefix$draft', store._take);
    return store;
  }

  Future<void> _take() async {
    final live = await _browser.heldLocks();
    // The lock says that this tab lives.
    await _hold(_owner);
    final found = [
      for (final record in await _browser.copies(_draft))
        if (_Copy.read(record) case final copy?
            when !live.contains('$_lockPrefix${copy.owner}'))
          copy,
    ]..sort((a, b) => a.at.compareTo(b.at));
    // Nobody else takes them while they are merged here.
    for (final copy in found) {
      await _hold(copy.owner);
    }
    if (found.isEmpty) return;
    final newest = found.removeLast();
    _dead = found;
    _drop.add(newest.owner);
    await write(_place, _taken = newest.text);
  }

  /// Holds the lock of the tab [owner] from now until this tab ends.
  Future<void> _hold(String owner) {
    final held = Completer<void>();
    unawaited(
      _browser.whileHeld('$_lockPrefix$owner', () {
        held.complete();
        return _end.future;
      }),
    );
    return held.future;
  }

  @override
  String? read(String place) => place == _place ? _taken : null;

  @override
  Future<void> write(String place, String copy) {
    _copy = copy;
    return _put();
  }

  /// Every write goes out at once, none waits for the one before it: a page
  /// that is closed has no time left.
  Future<void> _put({bool isClean = false}) async {
    final drop = [..._drop];
    final isKept = await _browser.keepCopy(
      _draft,
      _owner,
      isClean || _copy == null
          ? null
          : jsonEncode({
              'id': _draft,
              'owner': _owner,
              'at': DateTime.now().millisecondsSinceEpoch,
              'copy': _copy,
            }),
      drop: drop,
    );
    if (isKept) _drop.removeAll(drop);
  }

  /// Removes the copies in [orphans], once their edits are merged.
  Future<void> forget() {
    _drop.addAll([for (final copy in _dead) copy.owner]);
    _dead = const [];
    return _put();
  }

  /// Lets go of the lock. With [clean] nothing is unsaved and the copy goes.
  Future<void> close({required bool clean}) async {
    await _put(isClean: clean);
    _end.complete();
  }
}

/// A copy as a tab left it.
class _Copy {
  const new(this.owner, this.at, this.text);

  final String owner;
  final int at;

  /// A `WorkingCopy` as JSON.
  final String text;

  static _Copy? read(String record) => switch (jsonDecode(record)) {
    {
      'owner': final String owner,
      'at': final int at,
      'copy': final String text,
    } =>
      _Copy(owner, at, text),
    // The page before the Flutter one kept the text its edits grew from
    // beside the state it knew.
    {
      'owner': final String owner,
      'at': final int at,
      'baseVersion': final int version,
      'baseText': final String base,
      'sent': final String? sent,
      'text': final String text,
      'claude': final List<Object?> claude,
      'to': final String to,
      'subject': final String subject,
      'state':
          {
            'meta': final Map<String, Object?> meta,
            'text': final String known,
          } &&
          final Map<String, Object?> state,
    } =>
      _Copy(
        owner,
        at,
        jsonEncode({
          'server': known == base
              ? state
              : {
                  ...state,
                  'meta': {...meta, 'version': version},
                  'text': base,
                  // Both lie in the text it knew, not in this one.
                  'claude': const <Object?>[],
                  'proposals': const <Object?>[],
                },
          'text': text,
          'claude': claude,
          'to': to,
          'subject': subject,
          // It kept no language: an unsaved choice was never in there.
          'lang': meta['lang'],
          'revive': const <Object?>[],
          'drop': const <Object?>[],
          'sent': [?sent],
        }),
      ),
    _ => null,
  };
}
