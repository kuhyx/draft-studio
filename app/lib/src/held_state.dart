import 'dart:math';

import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/editor_scope.dart';
import 'package:material_ui/material_ui.dart';

/// What the cards and the marks in the text remember about the held answers
/// of one editor. It outlives the widgets: the cards move when the layout does.
class HeldDesk extends ChangeNotifier {
  new _(this._editor) {
    _editor.session.held.addListener(_prune);
  }

  /// The desk of [editor].
  factory of(Editor editor) => _desks[editor] ??= HeldDesk._(editor);

  static final Expando<HeldDesk> _desks = Expando();

  /// The codes of a refusal that the owner must see. Any other only says that
  /// the answer moved on, and the next listing shows how.
  static const loud = {'offline', 'server', 'bad-response', 'login-failed'};

  final Editor _editor;
  final Map<String, (String, List<bool?>)> _picks = {};
  final Set<String> _opened = {};
  final Set<String> _calling = {};
  final Map<String, int> _shaken = {};
  final Map<String, int> _hues = {};
  final Map<String, _Place> _places = {};

  /// The large view that is open, by request id.
  String? zoomed;

  void _prune() {
    final held = _editor.session.held.list;
    final answers = {for (final answer in held) answer.id};
    final requests = {
      for (final answer in held)
        for (final request in answer.requests) request.id,
    };
    _picks.removeWhere((id, _) => !requests.contains(id));
    _hues.removeWhere((id, _) => !answers.contains(id));
    _places.removeWhere((id, _) => !answers.contains(id));
  }

  static String _shape(HeldRequest request) =>
      [for (final write in request.writes) write.pair.join(' ')].join('\n');

  /// The owner's decision for each write of [request]; null while open.
  List<bool?> picks(HeldRequest request) => switch (_picks[request.id]) {
    // A request that now wants something else starts again.
    (final shape, final picks) when shape == _shape(request) => picks,
    _ => List.filled(request.writes.length, null),
  };

  void _pick(HeldRequest request, List<bool?> picks) {
    _picks[request.id] = (_shape(request), picks);
    notifyListeners();
  }

  /// Decides row [index]; the same decision again takes it back.
  void toggle(HeldRequest request, int index, {required bool allow}) {
    final now = [...picks(request)];
    now[index] = now[index] == allow ? null : allow;
    _pick(request, now);
  }

  /// Decides every row that is still open.
  void rest(HeldRequest request, {required bool allow}) =>
      _pick(request, [for (final pick in picks(request)) pick ?? allow]);

  /// Whether the line [key] is shown whole.
  bool isOpened(String key) => _opened.contains(key);

  /// Shows the line [key] whole, or short again.
  void flip(String key) {
    if (!_opened.remove(key)) _opened.add(key);
    notifyListeners();
  }

  /// Whether a call of this key is on its way.
  bool isCalling(String key) => _calling.contains(key);

  /// How often the row [key] was refused because another window is open.
  int shaken(String key) => _shaken[key] ?? 0;

  Future<DraftNotice?> _call(
    String key,
    String id,
    Future<DraftNotice?> Function() call,
  ) async {
    if (!_calling.add(key)) return null;
    notifyListeners();
    final notice = await call();
    _calling.remove(key);
    notifyListeners();
    _editor.desk.poke();
    final code = _editor.session.held.refusalOf(id);
    if (code != null) {
      if (loud.contains(code)) _editor.fail(code);
    } else if (notice == DraftNotice.offline ||
        notice == DraftNotice.stillWorking ||
        notice == DraftNotice.failed) {
      _editor.fail(Editor.codeOf(notice) ?? 'offline');
    }
    return notice;
  }

  /// Sends [picks] for [request]: one for each write, or one for all of it.
  Future<void> decide(HeldRequest request, List<bool> picks) async {
    if (_editor.session.held.isRunning(request.id)) return;
    zoomed = null;
    await _call(
      request.id,
      request.id,
      () => _editor.session.held.decide(request, picks),
    );
  }

  /// Sends the rows' decisions, only once every row has one.
  Future<void> send(HeldRequest request) async {
    final now = picks(request);
    if (now.isEmpty || now.contains(null)) return;
    await decide(request, [for (final pick in now) pick!]);
  }

  /// Takes the screenshots of [answer] again.
  Future<void> retry(HeldAnswer answer) => _call(
    'retry ${answer.id}',
    answer.id,
    () => _editor.session.held.retry(answer),
  );

  /// Lets go of [answer].
  Future<void> dismiss(HeldAnswer answer) => _call(
    'dismiss ${answer.id}',
    answer.id,
    () => _editor.session.held.dismiss(answer),
  );

  /// The key of the login row of [origin].
  static String loginKey(HeldAnswer answer, String origin) =>
      '${answer.id} $origin';

  /// Opens the login window of [origin] on the PC.
  Future<void> login(HeldAnswer answer, String origin) async {
    final key = loginKey(answer, origin);
    final notice = await _call(
      key,
      answer.id,
      () => _editor.session.held.login(answer, origin),
    );
    if (notice == DraftNotice.profileBusy) {
      _shaken[key] = shaken(key) + 1;
      notifyListeners();
    }
  }

  /// The colour of the card of answer [id] and of its place in the text. One
  /// stays with its answer; a new one takes the lowest that is free.
  Color hue(BuildContext context, String id) {
    final index = _hues[id] ??= () {
      var free = 0;
      while (_hues.containsValue(free)) {
        free++;
      }
      return free;
    }();
    final colors = [
      Theme.of(context).colorScheme.primary,
      const Color(0xFF398FC0),
      const Color(0xFF228736),
      const Color(0xFF8D58BB),
      const Color(0xFFC57293),
      const Color(0xFF686D2C),
    ];
    return colors[index % colors.length];
  }

  /// Where the place of [answer] is in the text now. Null when it has none, or
  /// when the owner changed it: then it means other words.
  Range? place(HeldAnswer answer) {
    final server = answer.span;
    if (server == null) return null;
    final text = _editor.session.body.text;
    var place = _places[answer.id];
    if (place == null || place.server != server) {
      place = _places[answer.id] = _Place(server, text);
    } else if (place.text != text) {
      place.follow(text);
    }
    final span = place.span;
    if (span == null) return null;
    final (from, to) = span;
    return from < to && to <= text.length ? span : null;
  }
}

class _Place {
  new(this.server, this.text) : span = server;

  final (int, int) server;
  String text;
  Range? span;

  void follow(String now) {
    final splices = diffChars(text, now);
    text = now;
    final old = span;
    if (old == null) return;
    final (from, to) = old;
    if (splices.any((s) => s.from < to && s.to > from)) {
      span = null;
      return;
    }
    final start = mapPos(splices, from, after: true);
    span = (start, max(start, mapPos(splices, to, after: false)));
  }
}
