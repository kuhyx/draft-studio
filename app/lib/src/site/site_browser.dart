/// The browser of the demo: no server, so the page's own writes are its event
/// stream, and there is no service worker.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:draft_studio_app/src/browser.dart';

/// The line on which the demo's tabs tell each other what changed.
const siteFeed = 'draft-studio-site-feed';

/// A [Browser] whose "server" is this page.
class SiteBrowser implements Browser {
  /// Wraps the real browser.
  new(this._inner);

  final Browser _inner;
  final StreamController<String> _own = StreamController.broadcast();

  // One end for saying and hearing, so a tab does not hear itself twice.
  late final TabLine _feed = _inner.line(siteFeed);
  late final Stream<String> _heard = _feed.heard.asBroadcastStream();

  /// Tells every tab, this one too, that the draft [id] was written.
  void changed(String id) {
    final data = jsonEncode({'id': id});
    _own.add(data);
    _feed.say(data);
  }

  @override
  Stream<String?> events(String path) {
    final subscriptions = <StreamSubscription<String>>[];
    late final StreamController<String?> out;
    out = StreamController<String?>(
      onListen: () {
        subscriptions.addAll([
          _own.stream.listen(out.add),
          _heard.listen(out.add),
        ]);
        out.add(null);
      },
      onCancel: () async {
        for (final subscription in subscriptions) {
          await subscription.cancel();
        }
      },
    );
    return out.stream;
  }

  @override
  TextClips? get clips => _inner.clips;

  @override
  set clips(TextClips? value) => _inner.clips = value;

  @override
  void startWorker(String path, void Function() onNew) {}

  @override
  Uri get origin => _inner.origin;

  @override
  String get build => _inner.build;

  @override
  List<String> get languages => _inner.languages;

  @override
  String localTime(DateTime at) => _inner.localTime(at);

  @override
  String? read(String key) => _inner.read(key);

  @override
  bool write(String key, String? value) => _inner.write(key, value);

  @override
  Future<List<String>> copies(String draft) => _inner.copies(draft);

  @override
  Future<bool> keepCopy(
    String draft,
    String owner,
    String? copy, {
    List<String> drop = const [],
  }) => _inner.keepCopy(draft, owner, copy, drop: drop);

  @override
  void mark(String name, String? value) => _inner.mark(name, value);

  @override
  void reload() => _inner.reload();

  @override
  Stream<void> get leaving => _inner.leaving;

  @override
  Stream<void> get shown => _inner.shown;

  @override
  bool get hidden => _inner.hidden;

  @override
  void tellCursor() => _inner.tellCursor();

  @override
  void language(String tag, {required bool isRtl}) =>
      _inner.language(tag, isRtl: isRtl);

  @override
  Stream<IncomingFiles> get files => _inner.files;

  @override
  TabLine line(String name) => _inner.line(name);

  @override
  Future<void> whileHeld(String name, Future<void> Function() body) =>
      _inner.whileHeld(name, body);

  @override
  Future<Set<String>> heldLocks() => _inner.heldLocks();

  @override
  void download(String name, String type, Uint8List bytes) =>
      _inner.download(name, type, bytes);
}
