import 'dart:async';

import 'package:draft_studio_app/src/ask_cards.dart';
import 'package:draft_studio_app/src/brief_form.dart';
import 'package:draft_studio_app/src/draft_text.dart';
import 'package:draft_studio_app/src/held_cards.dart';
import 'package:draft_studio_app/src/intake_form.dart';
import 'package:draft_studio_app/src/mail_fields.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_browser.dart';
import 'support/page.dart';

/// A draft as the server sends it.
Map<String, Object?> draft({
  String kind = 'mail',
  String phase = 'editing',
  List<Object?> proposals = const [],
  List<Object?> asks = const [],
  List<String> holds = const [],
}) => {
  'meta': {
    'id': 'a',
    'kind': kind,
    'version': 1,
    'to': '',
    'subject': '',
    'lang': '',
    'phase': phase,
    'brief': '',
    'intake': <Object?>[],
    'asks': asks,
  },
  'text': 'one two three',
  'claude': [
    [0, 3],
  ],
  'approved': false,
  'proposals': proposals,
  'holds': holds,
};

/// A server with a held answer on the draft.
PageServer holding({
  String phase = 'editing',
  List<Object?> failed = const [],
}) => PageServer({
  '/api/open': (_) => draft(phase: phase, holds: ['h1']),
  '/api/drafts/a/held': (_) => {
    'held': [
      {
        'id': 'h1',
        'kind': 'proposal',
        'from': 4,
        'to': 7,
        'requests': <Object?>[],
        'login': <Object?>[],
        'busy': false,
        'tries': 0,
        'failed': failed,
      },
    ],
    'released': <Object?>[],
  },
});

/// A browser that keeps the locks to itself until [free] is done.
class SlowBrowser extends FakeBrowser {
  final Completer<void> free = Completer();

  @override
  Future<Set<String>> heldLocks() async {
    await free.future;
    return await super.heldLocks();
  }
}

void main() {
  Future<FakeBrowser> show(
    WidgetTester tester,
    PageServer server, {
    Size size = const Size(1280, 800),
  }) async {
    final browser = FakeBrowser();
    await pumpPage(
      tester,
      browser: browser,
      server: server,
      at: '/d/?id=a',
      size: size,
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    return browser;
  }

  testWidgets('shows a mail and marks what it shows', (tester) async {
    final server = PageServer({
      '/api/open': (_) => draft(
        proposals: [
          {'id': 1, 'rev': 1, 'from': 4, 'to': 7, 'replacement': 'zwei'},
        ],
      ),
    });
    final browser = await show(tester, server);
    expect(browser.marks, containsPair('ready', '1'));
    expect(browser.marks, containsPair('kind', 'mail'));
    expect(browser.marks, containsPair('claude', '[[0,3]]'));
    expect(
      browser.marks['hunks'],
      '[{"id":1,"from":4,"to":7,"hunks":[[4,7,"zwei"]],"missing":[]}]',
    );
    expect(find.byType(DraftText), findsOneWidget);
    expect(find.byType(MailFields), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    expect(browser.marks, isNot(contains('ready')));
  });

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 20));
  }

  Axis beside(WidgetTester tester) => tester
      .widget<Flex>(
        find
            .ancestor(of: find.byType(DraftText), matching: find.byType(Flex))
            .first,
      )
      .direction;

  for (final (size, axis) in const [
    (Size(1280, 800), Axis.horizontal),
    (Size(600, 800), Axis.vertical),
  ]) {
    testWidgets('puts the cards $axis of the text', (tester) async {
      await show(
        tester,
        PageServer({
          '/api/open': (_) => draft(
            kind: 'text',
            asks: [
              {'span': 'one', 'question': 'Why?', 'answer': 'Because.'},
            ],
          ),
        }),
        size: size,
      );
      expect(find.byType(AskCards), findsOneWidget);
      expect(find.byType(MailFields), findsNothing);
      expect(beside(tester), axis);
      await close(tester);
    });

    testWidgets('puts what is held $axis of the text', (tester) async {
      final browser = await show(tester, holding(), size: size);
      expect(find.byType(HeldCards), findsOneWidget);
      expect(beside(tester), axis);
      expect(browser.marks, containsPair('held', '1'));
      expect(browser.marks, containsPair('status', 'busy'));
      await close(tester);
    });
  }

  for (final (name, count, height) in const [
    ('takes only the height it needs', 1, null),
    ('takes half of a low window at most', 40, 0.5),
  ]) {
    testWidgets('on a phone the card $name', (tester) async {
      await show(
        tester,
        PageServer({
          '/api/open': (_) => draft(
            kind: 'text',
            asks: [
              for (var i = 0; i < count; i++)
                {'span': 'one', 'question': 'Why?', 'answer': 'Because.'},
            ],
          ),
        }),
        size: const Size(390, 700),
      );
      final work = tester.getSize(
        find
            .ancestor(of: find.byType(DraftText), matching: find.byType(Flex))
            .first,
      );
      final cards = tester.getSize(find.byType(AskCards)).height;
      if (height == null) {
        expect(cards, lessThan(work.height * 0.4));
      } else {
        expect(cards, closeTo(work.height * height, 1));
      }
      // The text has all the rest.
      final text = tester.getSize(find.byType(DraftText)).height;
      expect(text + cards, closeTo(work.height, 24));
      await close(tester);
    });
  }

  testWidgets('on a high narrow window the cards end at 400', (tester) async {
    await show(
      tester,
      PageServer({
        '/api/open': (_) => draft(
          kind: 'text',
          asks: [
            for (var i = 0; i < 40; i++)
              {'span': 'one', 'question': 'Why?', 'answer': 'Because.'},
          ],
        ),
      }),
      size: const Size(600, 1400),
    );
    expect(tester.getSize(find.byType(AskCards)).height, 400);
    await close(tester);
  });

  testWidgets('waits for the owner where screenshots failed', (tester) async {
    final browser = await show(
      tester,
      holding(
        failed: [
          {'key': 'https://a.example', 'reason': 'timeout'},
        ],
      ),
    );
    expect(browser.marks, containsPair('status', 'saved'));
    await close(tester);
  });

  for (final (phase, form) in const [
    ('brief', BriefForm),
    ('intake', IntakeForm),
  ]) {
    testWidgets('shows the $phase form, and what is held', (tester) async {
      await show(tester, holding(phase: phase));
      expect(find.byType(form), findsOneWidget);
      expect(find.byType(HeldCards), findsOneWidget);
      expect(find.byType(DraftText), findsNothing);
      await close(tester);
    });
  }

  testWidgets('lets go of a draft closed before it opened', (tester) async {
    final browser = SlowBrowser();
    final server = PageServer();
    await pumpPage(tester, browser: browser, server: server, at: '/d/?id=a');
    await close(tester);
    browser.free.complete();
    await tester.pump(const Duration(seconds: 10));
    expect(server.calls, isNot(contains('POST /api/open')));
    expect(browser.marks, isNot(contains('ready')));
  });

  testWidgets('marks nothing on a page closed meanwhile', (tester) async {
    final answer = Completer<void>();
    final browser = FakeBrowser();
    await pumpPage(
      tester,
      browser: browser,
      server: PageServer({'/api/open': (_) => draft()}),
      at: '/d/?id=a',
      hold: (path) => path == '/api/open' ? answer.future : null,
    );
    await close(tester);
    answer.complete();
    await tester.pump(const Duration(seconds: 10));
    expect(browser.marks, isNot(contains('ready')));
  });

  testWidgets('says that a draft does not exist', (tester) async {
    final browser = await show(tester, PageServer());
    expect(browser.marks, containsPair('ready', '1'));
    expect(browser.marks, containsPair('status', 'error'));
    expect(find.bySemanticsIdentifier('status-error-not-found'), findsOne);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });
}
