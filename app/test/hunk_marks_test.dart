import 'dart:convert';

import 'package:draft_studio_app/src/buttons.dart';
import 'package:draft_studio_app/src/editor_page.dart';
import 'package:draft_studio_app/src/editor_scope.dart';
import 'package:draft_studio_app/src/hunk_marks.dart';
import 'package:draft_studio_app/src/text_marks.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'support/fake_browser.dart';
import 'support/page.dart';

const _text = 'one two three';

Map<String, Object?> _draft(
  List<Object?> proposals, {
  String text = _text,
  int version = 1,
}) => {
  'meta': {
    'id': 'a',
    'kind': 'text',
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
  'proposals': proposals,
};

Map<String, Object?> _proposal(
  int id,
  int from,
  int to,
  String replacement, {
  List<String> missing = const [],
}) => {
  'id': id,
  'rev': 1,
  'from': from,
  'to': to,
  'replacement': replacement,
  'missing': missing,
};

/// Opens the draft; answers its editor and what its text now shows.
Future<(Editor, TextMarks Function())> _show(
  WidgetTester tester,
  PageServer server,
) async {
  await pumpPage(
    tester,
    browser: FakeBrowser(),
    server: server,
    at: '/d/?id=a',
  );
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
  final layout = find.byType(EditorLayout);
  final editor = tester.widget<EditorLayout>(layout).editor;
  return (editor, () => hunkMarks(tester.element(layout), editor));
}

Future<void> _press(WidgetTester tester, String label, {int at = 0}) async {
  await tester.tap(
    find.byWidgetPredicate((w) => w is LineButton && w.label == label).at(at),
  );
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
}

Future<void> _leave(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 10));
}

Finder _buttons(String label) =>
    find.byWidgetPredicate((w) => w is LineButton && w.label == label);

void main() {
  testWidgets('nothing to show without a proposal', (tester) async {
    final (_, marks) = await _show(
      tester,
      PageServer({'/api/open': (_) => _draft([])}),
    );
    expect(marks().tints, isEmpty);
    expect(marks().grafts, isEmpty);
    await _leave(tester);
  });

  testWidgets('a word diff: struck old words, new words, one pair for all, '
      'the missing screenshot glyph', (tester) async {
    final (_, marks) = await _show(
      tester,
      PageServer({
        '/api/open': (_) => _draft([
          _proposal(1, 0, _text.length, 'one 2 three better', missing: ['k']),
        ]),
      }),
    );
    // The span, then the one replaced word.
    expect([for (final tint in marks().tints) tint.span], [(0, 13), (4, 7)]);
    expect(marks().tints.last.style.decoration, TextDecoration.lineThrough);
    expect([for (final g in marks().grafts) g.at], [7, 13, 13, 13]);
    expect(find.text('2'), findsOne);
    expect(find.text(' better'), findsOne);
    expect(_buttons('acceptHunk'), findsNWidgets(2));
    expect(_buttons('rejectHunk'), findsNWidgets(2));
    expect(_buttons('acceptAll'), findsOne);
    expect(_buttons('rejectAll'), findsOne);
    expect(find.bySemanticsIdentifier('hunk-1-0'), findsOne);
    expect(find.bySemanticsIdentifier('hunk-1-1'), findsOne);
    expect(find.bySemanticsIdentifier('missingImage'), findsOne);
    await _leave(tester);
  });

  testWidgets('grafts come in the order of the text, one pair for all after '
      'the last proposal', (tester) async {
    final (_, marks) = await _show(
      tester,
      PageServer({
        '/api/open': (_) => _draft([
          _proposal(2, 8, 13, 'drei'),
          // Only takes words away: no new words to show, and none to strike
          // in the second.
          _proposal(1, 0, 4, ''),
        ]),
      }),
    );
    expect([for (final g in marks().grafts) g.at], [4, 13, 13]);
    await _leave(tester);
  });

  testWidgets('accept one hunk: the server takes it, the other waits', (
    tester,
  ) async {
    final sent = <Object?>[];
    final server = PageServer({
      '/api/open': (_) =>
          _draft([_proposal(1, 0, _text.length, 'one 2 three better')]),
      '/api/drafts/a/proposals/1/accept': (http.Request request) {
        sent.add(jsonDecode(request.body));
        return _draft(
          [_proposal(1, 0, 11, 'one 2 three better')],
          text: 'one 2 three',
          version: 2,
        );
      },
    });
    final (editor, _) = await _show(tester, server);
    await _press(tester, 'acceptHunk');
    expect(sent, [
      {'rev': 1, 'text': 'one 2 three'},
    ]);
    expect(editor.session.body.text, 'one 2 three');
    expect(_buttons('acceptHunk'), findsOne);
    await _leave(tester);
  });

  testWidgets('reject one hunk: the server keeps the rest', (tester) async {
    final sent = <Object?>[];
    final server = PageServer({
      '/api/open': (_) =>
          _draft([_proposal(1, 0, _text.length, 'one 2 three better')]),
      '/api/drafts/a/proposals/1/reject': (http.Request request) {
        sent.add(jsonDecode(request.body));
        return _draft([
          _proposal(1, 0, _text.length, 'one two three better'),
        ], version: 2);
      },
    });
    final (editor, _) = await _show(tester, server);
    await _press(tester, 'rejectHunk');
    expect(sent, [
      {'rev': 1, 'replacement': 'one two three better'},
    ]);
    expect(editor.session.body.text, _text);
    expect(_buttons('rejectHunk'), findsOne);
    await _leave(tester);
  });

  testWidgets('accept all takes every proposal', (tester) async {
    final (editor, _) = await _show(
      tester,
      PageServer({
        '/api/open': (_) =>
            _draft([_proposal(1, 0, 3, '1'), _proposal(2, 8, 13, 'drei')]),
      }),
    );
    await _press(tester, 'acceptAll');
    expect(editor.session.body.text, '1 two drei');
    expect(_buttons('acceptAll'), findsNothing);
    await _leave(tester);
  });

  testWidgets('reject all is one undo step', (tester) async {
    final (editor, _) = await _show(
      tester,
      PageServer({
        '/api/open': (_) =>
            _draft([_proposal(1, 0, 3, '1'), _proposal(2, 8, 13, 'drei')]),
      }),
    );
    await _press(tester, 'rejectAll');
    expect(editor.session.proposals, isEmpty);
    expect(editor.session.body.text, _text);
    editor.undo();
    await tester.pump();
    expect(editor.session.proposals, hasLength(2));
    await _leave(tester);
  });

  testWidgets('a proposal of one hunk is settled whole', (tester) async {
    final (editor, _) = await _show(
      tester,
      PageServer({
        '/api/open': (_) => _draft([_proposal(1, 0, 3, '1')]),
      }),
    );
    await _press(tester, 'acceptHunk');
    expect(editor.session.body.text, '1 two three');
    await _leave(tester);
  });

  testWidgets('a change of the phone says who made it', (tester) async {
    await _show(
      tester,
      PageServer({
        '/api/open': (_) => _draft([
          {
            ..._proposal(1, 0, _text.length, 'one 2 three better'),
            'by': 'phoneModel',
          },
        ]),
      }),
    );
    expect(find.textContaining('small model on the phone'), findsOneWidget);
    await _leave(tester);
  });
}
