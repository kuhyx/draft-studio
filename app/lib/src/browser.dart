import 'dart:typed_data';

/// Picture files the user pasted, or dropped at a place on the page.
class IncomingFiles {
  /// Creates a batch; [at] is null for a paste.
  const new(this.files, {this.at});

  /// Name and content of each file.
  final List<({String name, String type, Uint8List bytes})> files;

  /// Where they were dropped, in logical pixels of the page.
  final ({double x, double y})? at;
}

/// A line between the tabs of one browser.
abstract interface class TabLine {
  /// What the other tabs said.
  Stream<String> get heard;

  /// Tells the other tabs [message].
  void say(String message);
}

/// What the page does itself with text that is copied, cut or pasted.
abstract interface class TextClips {
  /// What goes to the clipboard; a cut takes it out of the text. Null leaves
  /// it to the browser.
  String? copy({required bool isCut});

  /// Takes in [text]. False leaves it to the browser.
  bool paste(String text);
}

/// What the page needs from the browser and Flutter does not give.
///
/// The real one is `WebBrowser`; tests use a fake, so everything else runs on
/// the Dart VM.
abstract interface class Browser {
  /// The server this page came from.
  Uri get origin;

  /// The build id the server wrote into the page.
  String get build;

  /// The languages the user reads, best first, as `pl` or `en-GB`.
  List<String> get languages;

  /// [at] as the browser writes a date and time in the user's locale.
  String localTime(DateTime at);

  /// The stored value of [key], or null.
  String? read(String key);

  /// Stores [value] under [key]; null removes it. False: no room left. Chrome
  /// puts it on the disk seconds later: a killed browser forgets it.
  bool write(String key, String? value);

  /// The copies that tabs keep of [draft], each a JSON object. They outlive a
  /// killed browser. Empty when the browser cannot read them.
  Future<List<String>> copies(String draft);

  /// Keeps [copy], a JSON object with [draft] as `id` and [owner] as `owner`,
  /// in place of the last one of that tab; null removes it. The copies of the
  /// tabs [drop] go in the same step. False: it failed and nothing changed.
  Future<bool> keepCopy(
    String draft,
    String owner,
    String? copy, {
    List<String> drop,
  });

  /// Writes [value] on the page's body as `data-<name>`, or removes it for
  /// null. The tests in a real browser read these: `ready` when a screen has
  /// its data, `busy` while Claude works, `status`, and the text's marks.
  void mark(String name, String? value);

  /// Says on the page which language it is in and which way it reads.
  void language(String tag, {required bool isRtl});

  /// Loads the page again.
  void reload();

  /// Fires when the page goes away or into the background: the last moment to
  /// keep something.
  Stream<void> get leaving;

  /// The page got the focus, or can be seen again.
  Stream<void> get shown;

  /// Nobody can see the page now.
  bool get hidden;

  /// Tells the app now where the cursor of its field is. By itself the browser
  /// tells of a moved cursor only with its next frame.
  void tellCursor();

  /// Pictures pasted into or dropped on the page.
  Stream<IncomingFiles> get files;

  /// Who is asked first when text is copied, cut or pasted on the page.
  TextClips? clips;

  /// The server's event stream at [path]: null each time it (re)opens, else
  /// the data of one event. Reconnects by itself.
  Stream<String?> events(String path);

  /// The line called [name] between this browser's tabs.
  TabLine line(String name);

  /// Waits for the lock [name], runs [body], and keeps the lock until the
  /// body's future ends or the tab closes.
  Future<void> whileHeld(String name, Future<void> Function() body);

  /// The names of all locks that live tabs hold.
  Future<Set<String>> heldLocks();

  /// Starts the service worker at [path]. Calls [onNew] when a new build's
  /// worker took over a page that an older one served.
  void startWorker(String path, void Function() onNew);

  /// Saves [bytes] as the file [name] in the user's downloads.
  void download(String name, String type, Uint8List bytes);
}
