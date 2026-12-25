import 'dart:async';
import 'dart:convert';

import 'package:draft_studio_app/src/browser.dart';
import 'package:http/http.dart' as http;

/// Loads the page again when the server has a new build, so no tab runs old
/// code. What the page holds is kept first.
class BuildWatch {
  /// Starts asking every [every].
  new(this._http, this._browser, {this.every = const Duration(seconds: 5)}) {
    _browser.startWorker('/sw.js', () => unawaited(_reload()));
    _ticks = Timer.periodic(every, (_) => unawaited(look()));
  }

  final http.Client _http;
  final Browser _browser;

  /// How often the server is asked.
  final Duration every;

  /// Saves what the open page holds; runs before a reload.
  Future<void> Function()? keep;

  late final Timer _ticks;
  bool _reloading = false;

  /// Asks the server for its build and reloads if it is a new one.
  Future<void> look() async {
    try {
      final answer = await _http.get(Uri.parse('/version'));
      if (jsonDecode(answer.body) case {'build': final String build}
          when build != _browser.build) {
        await _reload();
      }
    } on Exception {
      // The server is down: the page goes on without it.
    }
  }

  Future<void> _reload() async {
    if (_reloading) return;
    _reloading = true;
    await keep?.call();
    _browser.reload();
  }

  /// Stops asking.
  void close() => _ticks.cancel();
}
