import 'package:design_system/design_system.dart';
import 'package:draft_studio_app/src/ask_cards.dart';
import 'package:draft_studio_app/src/editor_page.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_browser.dart';
import 'support/page.dart';

Map<String, Object?> _draft(List<Object?> asks) => {
  'meta': {
    'id': 'a',
    'kind': 'text',
    'version': 1,
    'to': '',
    'subject': '',
    'lang': '',
    'phase': 'editing',
    'brief': '',
    'intake': <Object?>[],
    'asks': asks,
    'by': 'phoneModel',
  },
  'text': 'one two three',
  'claude': [
    [0, 1],
  ],
  'approved': false,
  'proposals': <Object?>[],
};

Future<void> _show(WidgetTester tester, List<Object?> asks) async {
  await pumpPage(
    tester,
    browser: FakeBrowser(),
    server: PageServer({'/api/open': (_) => _draft(asks)}),
    at: '/d/?id=a',
  );
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
}

Future<void> _leave(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 10));
}

void main() {
  testWidgets('one card per question, the newest on top, words keep their own '
      'direction', (tester) async {
    await _show(tester, [
      {
        'span': 'one',
        'question': 'why?',
        'answer': 'because',
        'by': 'phoneModel',
      },
      {'span': 'שלום', 'question': 'what?', 'answer': 'a greeting'},
    ]);
    expect(
      find.descendant(
        of: find.byType(AskCards),
        matching: find.byType(AppCard),
      ),
      findsNWidgets(2),
    );
    expect(find.bySemanticsIdentifier('asks'), findsOne);
    // The card's, and the written page's: the draft names its writer too.
    expect(find.textContaining('small model on the phone'), findsNWidgets(2));
    expect(
      tester.getTopLeft(find.text('what?')).dy,
      lessThan(tester.getTopLeft(find.text('why?')).dy),
    );
    expect(
      tester.widget<Text>(find.text('שלום')).textDirection,
      TextDirection.rtl,
    );
    expect(
      tester.widget<Text>(find.text('because')).textDirection,
      TextDirection.ltr,
    );
    await _leave(tester);
  });

  testWidgets('no panel without a question', (tester) async {
    await _show(tester, []);
    expect(find.byType(AskCards), findsNothing);
    final editor = tester
        .widget<EditorLayout>(find.byType(EditorLayout))
        .editor;
    await tester.pumpWidget(
      Directionality(textDirection: TextDirection.ltr, child: AskCards(editor)),
    );
    expect(find.byType(AppCard), findsNothing);
    await _leave(tester);
  });
}
