import 'dart:async';
import 'dart:convert';

import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/browser.dart';

/// Keeps this tab's copy of one draft in the browser, so a reload, a crash or
/// a dead server loses no edit.
///
/// Each tab writes under its own name and holds a lock of that name while it
/// lives. A copy whose lock is free belongs to a dead tab: the next tab that
/// opens the draft takes it over.
class TabCopies implements CopyStore {
  new _(this._browser, this._place, this._owner, this._taken, this.orphans);

  static const _prefix = 'draft-studio.copy/';
  static const _lockPrefix = 'draft-studio-tab-';

  final Browser _browser;
  final String _place;
  final String _owner;

  /// The copy the page opens with, from the tab that died last.
  final String? _taken;

  /// Copies of other dead tabs, oldest first: `DraftSession.absorb` merges
  /// them, then [forget] removes them.
  final List<String> orphans;

  final Completer<void> _end = Completer();
  List<String> _dead = const [];

  /// Opens the store of the draft kept at [place] for the tab [owner].
  static Future<TabCopies> open(
    Browser browser, {
    required String place,
    required String owner,
  }) async {
    final live = await browser.heldLocks();
    final found = [
      for (final key in browser.keys(_prefix))
        if (_Copy.read(browser, key) case final copy?
            when copy.place == place &&
                !live.contains('$_lockPrefix${copy.owner}'))
          copy,
    ]..sort((a, b) => a.at.compareTo(b.at));
    final newest = found.isEmpty ? null : found.removeLast();
    final store = TabCopies._(browser, place, owner, newest?.text, [
      for (final copy in found) copy.text,
    ]).._dead = [for (final copy in found) copy.key];
    // The lock says that this tab lives; it ends with the tab.
    unawaited(browser.whileHeld('$_lockPrefix$owner', () => store._end.future));
    if (newest != null) {
      await store.write(place, newest.text);
      browser.write(newest.key, null);
    }
    return store;
  }

  String get _key => '$_prefix$_owner/$_place';

  @override
  String? read(String place) => place == _place ? _taken : null;

  @override
  Future<void> write(String place, String copy) async {
    final record = jsonEncode({
      'owner': _owner,
      'place': place,
      'at': DateTime.now().millisecondsSinceEpoch,
      'copy': copy,
    });
    if (_browser.write(_key, record)) return;
    // No room: copies without unsaved edits are on the server anyway.
    final live = await _browser.heldLocks();
    for (final key in _browser.keys(_prefix)) {
      final other = _Copy.read(_browser, key);
      if (other != null &&
          (live.contains('$_lockPrefix${other.owner}') || other.isDirty)) {
        continue;
      }
      _browser.write(key, null);
    }
    _browser.write(_key, record);
  }

  /// Removes the copies in [orphans], once their edits are merged.
  void forget() {
    for (final key in _dead) {
      _browser.write(key, null);
    }
    _dead = const [];
  }

  /// Lets go of the lock. With [clean] nothing is unsaved and the copy goes.
  void close({required bool clean}) {
    if (clean) _browser.write(_key, null);
    _end.complete();
  }
}

class _Copy {
  const new(this.key, this.owner, this.place, this.at, this.text);

  final String key;
  final String owner;
  final String place;
  final int at;
  final String text;

  static _Copy? read(Browser browser, String key) {
    try {
      return switch (jsonDecode(browser.read(key) ?? '')) {
        {
          'owner': final String owner,
          'place': final String place,
          'at': final int at,
          'copy': final String text,
        } =>
          _Copy(key, owner, place, at, text),
        _ => null,
      };
    } on FormatException {
      return null;
    }
  }

  bool get isDirty {
    try {
      return WorkingCopy.fromJson(
        DraftSeed.listed(id: place, isMail: false),
        jsonDecode(text),
      ).isDirty;
    } on FormatException {
      return false;
    }
  }
}
