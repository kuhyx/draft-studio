/// Session-only cookies, kept across browser restarts for at most 12 hours.
///
/// kuhy's login lives in a cookie with no expiry: chromium drops those when it
/// exits, so the headless capture that follows the login window would find
/// itself logged out. The login window saves its session cookies here while it
/// is open and every headless run restores them before its first navigation and
/// refreshes them on the way out. Cookies with an expiry are not stored: the
/// profile's own Cookies DB keeps them.
///
/// The file sits in the 0700 capture profile, mode 0600, like the Cookies DB.
/// Values never reach a log. Restored cookies stay session cookies (no expiry
/// is set), so chromium never writes them to its own DB past the cap: 12 h
/// after the cookie was first seen, it is dropped. Saves merge by (name,
/// domain, path): a poll made before the login finished never wipes a jar.
library;

import 'dart:io';

import 'package:draft_studio_server/src/capture/cdp.dart';
import 'package:draft_studio_server/src/capture/errors.dart';
import 'package:draft_studio_server/src/capture/private.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/log.dart';
import 'package:path/path.dart' as p;

/// The jar's name in the profile.
const jarFile = 'session-cookies.json';

/// How long a session cookie is kept, in seconds.
const int maxCookieAgeS = 12 * 3600;

/// `Storage.setCookies`' fields; getCookies also reports others.
const List<String> cookieFields = [
  'name', 'value', 'domain', 'path', 'secure', 'httpOnly', //
  'sameSite', 'priority', 'sourceScheme', 'sourcePort',
];

(String, String, String) _key(Json cookie) =>
    ('${cookie['name']}', '${cookie['domain']}', '${cookie['path']}');

/// [load] into a browser, [save] out of it; both only ever log a failure.
class CookieJar {
  /// The jar of the profile at [profile]; [wall] is the time in seconds.
  new(this.profile, {double Function()? wall})
    : wall = wall ?? (() => DateTime.now().microsecondsSinceEpoch / 1e6),
      path = p.join(profile, jarFile);

  /// The capture profile.
  final String profile;

  /// The clock.
  final double Function() wall;

  /// The file.
  final String path;

  /// A jar was written before (a headless run only refreshes an existing one).
  bool exists() => File(path).existsSync();

  /// The stored entries that are still young; junk of any shape counts as an
  /// empty jar.
  List<Json> _entries() {
    final Object? raw;
    try {
      raw = jsonObject(File(path).readAsStringSync())['cookies'];
    } on Object catch (_) {
      return [];
    }
    if (raw is! List<Object?>) return [];
    final now = wall();
    return [
      for (final entry in raw)
        if (entry case {'cookie': Json _, 'seen': final num seen}
            when now - seen < maxCookieAgeS)
          entry as Json,
    ];
  }

  /// Restore the stored cookies into the default browser context; how many
  /// were sent.
  Future<int> load(Cdp cdp) async {
    final cookies = [for (final entry in _entries()) entry['cookie']];
    if (cookies.isEmpty) return 0;
    try {
      await cdp.call('Storage.setCookies', params: {'cookies': cookies});
    } on CaptureError catch (e) {
      log.warning('capture: cookie jar not restored: ${e.code}');
      return 0;
    }
    return cookies.length;
  }

  /// Merge the browser's session cookies into the file.
  Future<void> save(Cdp cdp) async {
    final Json reply;
    try {
      reply = await cdp.call('Storage.getCookies');
    } on CaptureError catch (e) {
      log.warning('capture: cookie jar not saved: ${e.code}');
      return;
    }
    final live = reply['cookies'] as List<Object?>? ?? const [];
    final merged = {
      for (final entry in _entries()) _key(entry['cookie']! as Json): entry,
    };
    final now = wall();
    for (final cookie in live.cast<Json>()) {
      if (cookie['session'] != true) continue;
      final key = _key(cookie);
      merged[key] = {
        'seen': merged[key] == null ? now : merged[key]!['seen'],
        'cookie': {
          for (final field in cookieFields)
            if (cookie.containsKey(field)) field: cookie[field],
        },
      };
    }
    _write(merged.values.toList());
  }

  void _write(List<Json> entries) {
    final temp = File(p.setExtension(path, '.tmp'));
    try {
      ensurePrivate(profile);
      // Private before the first byte of a cookie is in it.
      temp.writeAsStringSync('');
      modeTool('chmod', ['600', '--', temp.path]);
      temp
        ..writeAsStringSync(encode({'cookies': entries}))
        ..renameSync(path);
    } on FileSystemException catch (e) {
      log.warning('capture: cookie jar not written: ${e.runtimeType}');
      if (temp.existsSync()) temp.deleteSync();
    }
  }
}
