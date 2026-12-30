import 'dart:async';
import 'dart:typed_data';

import 'package:draft_studio_app/src/browser.dart';

/// A browser in memory. Give two of them the same [stored], [kept], [locks]
/// and [lines] and they are two tabs.
class FakeBrowser implements Browser {
  FakeBrowser({
    Map<String, String>? stored,
    Map<(String, String), String>? kept,
    Map<String, Future<void>>? locks,
    Map<String, List<FakeLine>>? lines,
  }) : stored = stored ?? {},
       kept = kept ?? {},
       locks = locks ?? {},
       lines = lines ?? {};

  /// What localStorage holds.
  final Map<String, String> stored;

  /// What the database holds, by draft and tab.
  final Map<(String, String), String> kept;

  /// The held locks by name; each future ends when its holder lets go.
  final Map<String, Future<void>> locks;

  /// The tabs on each line.
  final Map<String, List<FakeLine>> lines;

  /// `data-<name>` on the page's body.
  final Map<String, String> marks = {};

  final List<({String name, String type, Uint8List bytes})> downloads = [];
  int reloads = 0;
  bool full = false;

  /// Called by a new build's service worker.
  void Function() onNewWorker = () {};

  final StreamController<String?> served = StreamController();
  final StreamController<void> leave = StreamController.broadcast(sync: true);
  final StreamController<IncomingFiles> incoming = StreamController.broadcast(
    sync: true,
  );

  @override
  Uri get origin => Uri.parse('http://127.0.0.1:18797');

  @override
  String build = 'one';

  @override
  List<String> languages = ['en-GB'];

  @override
  String localTime(DateTime at) => 'local ${at.millisecondsSinceEpoch}';

  @override
  String? read(String key) => stored[key];

  @override
  bool write(String key, String? value) {
    if (full && value != null) return false;
    value == null ? stored.remove(key) : stored[key] = value;
    return true;
  }

  @override
  Future<List<String>> copies(String draft) async => [
    for (final MapEntry(key: (id, _), :value) in kept.entries)
      if (id == draft) value,
  ];

  @override
  Future<bool> keepCopy(
    String draft,
    String owner,
    String? copy, {
    List<String> drop = const [],
  }) async {
    if (full) return false;
    kept.removeWhere((key, _) => key.$1 == draft && drop.contains(key.$2));
    copy == null ? kept.remove((draft, owner)) : kept[(draft, owner)] = copy;
    return true;
  }

  @override
  void mark(String name, String? value) =>
      value == null ? marks.remove(name) : marks[name] = value;

  /// The language last said, as `en ltr`.
  String? said;

  @override
  void language(String tag, {required bool isRtl}) =>
      said = '$tag ${isRtl ? 'rtl' : 'ltr'}';

  @override
  void reload() => reloads++;

  @override
  Stream<void> get leaving => leave.stream;

  /// Says the page was focused or is seen again.
  final StreamController<void> show = StreamController.broadcast();

  @override
  Stream<void> get shown => show.stream;

  @override
  bool hidden = false;

  /// What the page's field answers when it is asked for its cursor.
  void Function()? cursor;

  @override
  void tellCursor() => cursor?.call();

  @override
  Stream<IncomingFiles> get files => incoming.stream;

  @override
  TextClips? clips;

  @override
  Stream<String?> events(String path) => served.stream;

  @override
  TabLine line(String name) {
    final line = FakeLine(lines.putIfAbsent(name, () => []));
    line.tabs.add(line);
    return line;
  }

  @override
  Future<void> whileHeld(String name, Future<void> Function() body) async {
    while (locks[name] != null) {
      await locks[name];
    }
    final end = Completer<void>();
    locks[name] = end.future;
    await body();
    locks.remove(name);
    end.complete();
  }

  @override
  Future<Set<String>> heldLocks() async => {...locks.keys};

  @override
  void startWorker(String path, void Function() onNew) => onNewWorker = onNew;

  @override
  void download(String name, String type, Uint8List bytes) =>
      downloads.add((name: name, type: type, bytes: bytes));
}

/// One tab's end of a line: the others hear it, it does not hear itself.
class FakeLine implements TabLine {
  FakeLine(this.tabs);

  final List<FakeLine> tabs;
  final StreamController<String> _heard = StreamController.broadcast(
    sync: true,
  );

  @override
  Stream<String> get heard => _heard.stream;

  @override
  void say(String message) {
    for (final tab in tabs) {
      if (tab != this) tab._heard.add(message);
    }
  }
}
