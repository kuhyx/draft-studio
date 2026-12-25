import 'dart:async';
import 'dart:convert';

import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/editor_page.dart';
import 'package:draft_studio_app/src/editor_scope.dart';
import 'package:draft_studio_app/src/status.dart';
import 'package:draft_studio_app/src/text_marks.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'support/fake_browser.dart';
import 'support/page.dart';

/// The server of one draft with the text [text], as far as these tests go.
class OneDraft {
  String text = 'one two three';
  int version = 1;
  bool off = false;
  String? refuse;

  late final PageServer server = PageServer({
    '/api/open': (_) => _answer(() => state),
    '/api/drafts/a/save': (request) => _answer(() {
      text = (jsonDecode(request.body) as Map)['text'] as String;
      version++;
      return state;
    }),
    '/api/drafts/a/history': (_) => _answer(() => {'versions': <Object?>[]}),
  });

  Object _answer(Object Function() good) {
    if (off) throw http.ClientException('off');
    if (refuse case final code?) {
      return http.Response(jsonEncode({'error': code}), 400);
    }
    return good();
  }

  Map<String, Object?> get state => {
    'meta': {
      'id': 'a',
      'kind': 'mail',
      'version': version,
      'to': '',
      'subject': '',
      'lang': '',
      'phase': 'editing',
      'brief': '',
      'intake': <Object?>[],
      'asks': <Object?>[],
    },
    'text': text,
    'claude': <Object?>[],
    'approved': false,
    'proposals': <Object?>[],
  };
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
}

Future<Editor> show(
  WidgetTester tester,
  OneDraft draft, [
  FakeBrowser? browser,
]) async {
  await pumpPage(
    tester,
    browser: browser ?? FakeBrowser(),
    server: draft.server,
    at: '/d/?id=a',
  );
  await settle(tester);
  return tester.widget<EditorLayout>(find.byType(EditorLayout)).editor;
}

Future<void> close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 20));
}

void main() {
  test('names the error of each notice that is one', () {
    final codes = {
      for (final notice in DraftNotice.values)
        notice.name: ?Editor.codeOf(notice),
    };
    expect(codes, {
      'claude': 'claude',
      'gmail': 'gmail',
      'notApproved': 'not-approved',
      'noRecipient': 'no-recipient',
      'missingAsset': 'missing-asset',
      'badImage': 'bad-image',
      'profileBusy': 'profile-busy',
      'tooLarge': 'too-large',
      'stale': 'stale',
      'offline': 'offline',
      'failed': 'server',
    });
    expect(Editor.codeOf(null), isNull);
  });

  testWidgets('marks the last signal on the page', (tester) async {
    final browser = FakeBrowser();
    final editor = await show(tester, OneDraft(), browser);
    editor.session.signals.pulse(SignalKind.failed, (0, 3));
    expect(browser.marks, containsPair('signal', 'failed'));
    await close(tester);
    expect(browser.marks, isNot(contains('signal')));
  });

  testWidgets('keeps the looks that a part adds to the text', (tester) async {
    final span = (0, DateTime.now().year);
    final tint = TextTint(span, TextStyle(fontSize: span.$2.toDouble()));
    final graft = TextGraft(span.$2, SizedBox(width: span.$2.toDouble()));
    expect(tint.span, span);
    expect((graft.at, graft.isBlock), (span.$2, false));
  });

  testWidgets('is busy until the last call ends', (tester) async {
    final editor = await show(tester, OneDraft());
    final one = Completer<DraftNotice?>();
    final two = Completer<DraftNotice?>();
    final first = editor.run(() => one.future);
    final second = editor.run(() => two.future);
    expect(editor.isBusy, isTrue);
    expect(editor.status.value, PageStatus.busy);
    one.complete(null);
    expect(await first, isNull);
    expect(editor.isBusy, isTrue);
    two.complete(DraftNotice.held);
    expect(await second, DraftNotice.held);
    expect(editor.isBusy, isFalse);
    expect(editor.status.value, PageStatus.saved);
    await close(tester);
  });

  testWidgets('shows the errors of a call', (tester) async {
    final editor = await show(tester, OneDraft());
    Future<void> expectCode(
      Future<DraftNotice?> Function() work,
      String code,
    ) async {
      await editor.run(work);
      expect(editor.status.value.code, code);
    }

    await expectCode(() async => DraftNotice.badImage, 'bad-image');
    await expectCode(
      () async => throw const DraftApiException('claude-busy'),
      'claude-busy',
    );
    await expectCode(() async => throw Exception('odd'), 'server');
    expect(editor.isBusy, isFalse);
    await close(tester);
  });

  testWidgets('says nothing once the page is closed', (tester) async {
    final editor = await show(tester, OneDraft());
    final late = Completer<DraftNotice?>();
    final run = editor.run(() => late.future);
    await close(tester);
    late.complete(DraftNotice.failed);
    expect(await run, DraftNotice.failed);
  });

  testWidgets('tells an edit on its way from a saved one', (tester) async {
    final draft = OneDraft();
    final editor = await show(tester, draft);
    expect(editor.isMail, isTrue);
    editor.session.type('one two three four');
    expect(editor.status.value, PageStatus.unsaved);
    await tester.pump(const Duration(seconds: 1));
    await settle(tester);
    expect(draft.text, 'one two three four');
    expect(editor.status.value, PageStatus.saved);
    await close(tester);
  });

  testWidgets('reports a lost server once, until it is back', (tester) async {
    final draft = OneDraft();
    final editor = await show(tester, draft);
    final shown = <String>[];
    editor.status.addListener(() => shown.add(editor.status.value.code));
    draft.off = true;
    editor.session.type('one two three four');
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(seconds: 3));
      await settle(tester);
    }
    expect(shown.where((code) => code == 'offline'), hasLength(1));
    expect(editor.status.value.code, 'offline');
    draft.off = false;
    await tester.pump(const Duration(seconds: 3));
    await settle(tester);
    expect(draft.text, 'one two three four');
    expect(editor.status.value, PageStatus.saved);
    await close(tester);
  });

  testWidgets('keeps the error for an edit made while the server is gone', (
    tester,
  ) async {
    final draft = OneDraft();
    final editor = await show(tester, draft);
    draft.off = true;
    await editor.session.sync();
    await settle(tester);
    expect(editor.status.value.code, 'offline');
    editor.session.type('one two three four');
    for (var i = 0; i < 2; i++) {
      await tester.pump(const Duration(seconds: 3));
      await settle(tester);
      expect(editor.status.value.code, 'offline');
    }
    draft.off = false;
    await tester.pump(const Duration(seconds: 3));
    await settle(tester);
    expect(draft.text, 'one two three four');
    expect(editor.status.value, PageStatus.saved);
    await close(tester);
  });

  testWidgets('clears the error when nothing waited to be sent', (
    tester,
  ) async {
    final draft = OneDraft()..refuse = 'bad-json';
    final editor = await show(tester, draft);
    expect(editor.status.value.code, 'bad-json');
    draft.refuse = null;
    await editor.session.sync();
    await settle(tester);
    expect(editor.status.value, PageStatus.saved);
    await close(tester);
  });

  testWidgets('keeps an error of a call over the offline status', (
    tester,
  ) async {
    final draft = OneDraft();
    final editor = await show(tester, draft);
    draft.off = true;
    await editor.session.sync();
    await editor.run(() async => DraftNotice.tooLarge);
    expect(editor.status.value.code, 'too-large');
    draft.off = false;
    await tester.pump(const Duration(seconds: 3));
    await settle(tester);
    expect(editor.status.value, PageStatus.saved);
    await close(tester);
  });

  testWidgets('undoes past its own steps, and by keys', (tester) async {
    final draft = OneDraft();
    final editor = await show(tester, draft);
    editor.undo();
    await settle(tester);
    expect(draft.server.calls, contains('GET /api/drafts/a/history'));

    final keys = tester.widget<CallbackShortcuts>(
      find.byType(CallbackShortcuts).last,
    );
    void press(LogicalKeyboardKey key, {bool shift = false}) {
      for (final MapEntry(key: activator, value: act)
          in keys.bindings.entries) {
        final single = activator as SingleActivator;
        if (single.trigger == key && single.shift == shift && single.control) {
          act();
        }
      }
    }

    editor.session.type('one two');
    press(LogicalKeyboardKey.keyZ);
    expect(editor.session.body.text, 'one two three');
    press(LogicalKeyboardKey.keyY);
    expect(editor.session.body.text, 'one two');
    press(LogicalKeyboardKey.keyZ);
    press(LogicalKeyboardKey.keyZ, shift: true);
    expect(editor.session.body.text, 'one two');
    expect(keys.bindings, hasLength(6));
    await close(tester);
  });
}
