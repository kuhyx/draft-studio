import 'dart:convert';

import 'package:design_system/testing.dart';
import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/draft_text.dart';
import 'package:draft_studio_app/src/editor_page.dart';
import 'package:draft_studio_app/src/editor_scope.dart';
import 'package:draft_studio_app/src/grafted_text.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'fake_browser.dart';
import 'page.dart';

/// A change of Claude as the server sends it.
Map<String, Object?> change(
  int from,
  int to,
  String replacement, {
  int id = 1,
  int rev = 1,
}) => {
  'id': id,
  'rev': rev,
  'from': from,
  'to': to,
  'replacement': replacement,
};

/// One draft on a server in memory, opened in the whole page. The server
/// keeps what the page saves. End each test with [close].
class DraftKit {
  /// A draft with [text]; [answers] come before the kit's own, by path.
  new(
    this.tester, {
    this.text = 'one two three',
    this.kind = 'text',
    this.lang = '',
    this.claude = const [],
    this.proposals = const [],
    Map<String, Answer> answers = const {},
  }) {
    server.answers.addAll({
      '/api/open': (_) => state,
      '/api/drafts/a/save': _save,
      '/api/drafts/a/ask': (request) => _heard('ask', request, {'ok': true}),
      '/api/drafts/a/propose': (request) =>
          _heard('propose', request, {'ok': true}),
      ...answers,
    });
  }

  final WidgetTester tester;
  final FakeBrowser browser = FakeBrowser();
  final PageServer server = PageServer();

  /// What the server holds now.
  String text;
  String kind;
  String lang;
  List<Object?> claude;
  List<Object?> proposals;
  int version = 1;
  Object? _to = '';

  /// The questions and rewrites the server got, by the end of their path.
  final List<(String, Map<String, Object?>)> asked = [];

  /// The draft as `/api/open` gives it.
  Map<String, Object?> get state => {
    'meta': {
      'id': 'a',
      'kind': kind,
      'version': version,
      'to': _to,
      'subject': '',
      'lang': lang,
      'phase': 'editing',
      'brief': '',
      'intake': <Object?>[],
      'asks': <Object?>[],
    },
    'text': text,
    'claude': claude,
    'approved': false,
    'proposals': proposals,
    'holds': <Object?>[],
  };

  static Map<String, Object?> _body(http.Request request) =>
      jsonDecode(request.body) as Map<String, Object?>;

  Object? _heard(String name, http.Request request, Object? answer) {
    asked.add((name, _body(request)));
    return answer;
  }

  Object? _save(http.Request request) {
    final patch = _body(request);
    final dropped = patch['drop'] as List<Object?>? ?? const [];
    text = patch['text']! as String;
    claude = patch['claude']! as List<Object?>;
    _to = patch['to'] ?? _to;
    proposals = [
      for (final one in proposals.cast<Map<String, Object?>>())
        if (!dropped.contains(one['id'])) one,
      ...?patch['revive'] as List<Object?>?,
    ];
    version++;
    return state;
  }

  /// Shows the draft in a window of [size].
  Future<void> open({Size size = const Size(1280, 800)}) async {
    await pumpPage(
      tester,
      browser: browser,
      server: server,
      at: '/d/?id=a',
      size: size,
    );
    await settle();
  }

  /// Lets answers that are on their way arrive.
  Future<void> settle() async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
  }

  /// Leaves the page and lets its timers end.
  Future<void> close() async {
    // A mark caught while it fades is no state of the page: let it go first.
    await tester.pump(Signals.failedShown);
    await tester.pump();
    // Every state a test ends in holds WCAG 2.2 AAA.
    await expectWcagAaa(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 20));
  }

  /// The open draft.
  Editor get editor =>
      tester.widget<EditorLayout>(find.byType(EditorLayout)).editor;

  /// The text as the page holds it.
  String get body => editor.session.body.text;

  /// The field of the draft's text.
  Finder get field => find
      .descendant(of: find.byType(DraftText), matching: find.byType(TextField))
      .first;

  /// The innermost place in the field, where its keys and intents start.
  BuildContext get fieldContext => editor.textFocus.context!;

  /// What the field shows.
  GraftedText get shown =>
      tester.widget<TextField>(field).controller! as GraftedText;

  /// Puts the owner in the text with [from] to [to] of the draft selected,
  /// or with the cursor at [from].
  Future<void> select(int from, [int? to]) async {
    editor.textFocus.requestFocus();
    await tester.pump();
    shown.selection = TextSelection(
      baseOffset: shown.toField(from),
      extentOffset: shown.toField(to ?? from),
    );
    await settle();
  }

  /// Presses [key] with the held keys; [place] is where another keyboard has
  /// it.
  Future<void> press(
    LogicalKeyboardKey key, {
    PhysicalKeyboardKey? place,
    bool control = false,
    bool shift = false,
    bool alt = false,
    bool meta = false,
  }) async {
    final held = [
      if (control) LogicalKeyboardKey.control,
      if (shift) LogicalKeyboardKey.shift,
      if (alt) LogicalKeyboardKey.alt,
      if (meta) LogicalKeyboardKey.meta,
    ];
    for (final one in held) {
      await tester.sendKeyDownEvent(one);
    }
    await tester.sendKeyEvent(key, physicalKey: place);
    for (final one in held.reversed) {
      await tester.sendKeyUpEvent(one);
    }
    await settle();
  }

  /// Types [words] over the selection, as the keyboard does.
  Future<void> write(String words) async {
    final now = shown.value;
    tester.testTextInput.updateEditingValue(now.replaced(now.selection, words));
    await settle();
  }

  /// The button with [label], a key of the locale files.
  Finder button(String label) => find.bySemanticsIdentifier(label);

  /// Presses the button with [label].
  Future<void> tap(String label) async {
    await tester.tap(button(label));
    await settle();
  }
}
