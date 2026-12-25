import 'package:draft_studio/src/draft_editor.dart';
import 'package:draft_studio/src/held.dart';
import 'package:draft_studio/src/held_card.dart';
import 'package:draft_studio/src/models.dart';
import 'package:draft_studio/src/notice.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/editor_screen.dart';
import 'support/fake_server.dart';

Json request(String id, {Object? blocked, Object? announces, String? reason}) =>
    {
      'id': id,
      'reason': reason ?? 'request',
      'detail': 'Zapisz',
      'blocked': blocked,
      'announces': announces,
    };

Json hold({
  List<Json> requests = const [],
  List<String> login = const [],
  bool busy = false,
  int tries = 0,
  List<Json> failed = const [],
  int? from = 4,
  int? to = 7,
}) => {
  'id': 'h1',
  'kind': 'proposal',
  'from': from,
  'to': to,
  'requests': requests,
  'login': login,
  'busy': busy,
  'tries': tries,
  'failed': failed,
};

Future<void> press(WidgetTester tester, Finder what) async {
  await tester.ensureVisible(what);
  await tester.tap(what);
  await tester.pumpAndSettle();
}

/// Lets the editor look for news.
Future<void> news(WidgetTester tester) async {
  await tester.pump(DraftEditor.every);
  await tester.pumpAndSettle();
}

VoidCallback? pressed(WidgetTester tester, String label) => tester
    .widget<ButtonStyleButton>(
      find.ancestor(
        of: find.text(label),
        matching: find.bySubtype<ButtonStyleButton>(),
      ),
    )
    .onPressed;

void main() {
  setUpScreen();

  test('reads what the server says, and nothing else', () {
    for (final (reason, word) in [
      ('deny-list', 'harm'),
      ('submit', 'sends a form'),
      ('input', 'type'),
      ('form-submit', 'send a form'),
      ('new-one', 'send something'),
    ]) {
      final listing = readHeld({
        'held': [
          hold(requests: [request('r', reason: reason)]),
          3,
        ],
        'released': [3],
      });
      expect(listing.held.single.requests.single.why, contains(word));
      expect(listing.released, isEmpty);
    }
    expect(() => readHeld(1), throwsFormatException);
    // Half a list of writes must not look like all of them.
    final odd = request(
      'r',
      blocked: [
        ['POST', 'https://a.b'],
        7,
      ],
    );
    final held = readHeld({
      'held': [
        hold(requests: [odd, {}]),
      ],
      'released': <Object?>[],
    }).held;
    expect(held.single.requests.single.writes, isEmpty);
  });

  testWidgets('each write needs a decision before anything goes', (
    tester,
  ) async {
    server
      ..rewrite = ((_) => 'two')
      ..held = [
        hold(
          requests: [
            request(
              'r1',
              blocked: [
                ['POST', 'https://a.b/1'],
                ['OPTIONS', 'https://a.b/2'],
                ['PUT', 'https://a.b/3'],
              ],
              announces: [null, 'delete'],
            ),
          ],
        ),
      ];
    await show(tester);
    expect(find.text('Claude waits for you'), findsOneWidget);
    expect(find.text('About: two'), findsOneWidget);
    expect(find.textContaining('DELETE https://a.b/2 (the'), findsOneWidget);
    expect(find.byTooltip('This picture is missing'), findsOneWidget);
    expect(pressed(tester, 'Send'), isNull);
    await press(tester, find.text('Allow').first);
    await press(tester, find.text('Allow').first);
    await press(tester, find.text('Allow').first);
    expect(pressed(tester, 'Send'), isNull);
    await press(tester, find.text('Deny').at(1));
    await press(tester, find.text('Allow the rest'));
    expect(pressed(tester, 'Allow the rest'), isNull);
    expect(server.decided, isEmpty);
    await press(tester, find.text('Send'));
    expect(server.decided.single.$1, 'captures/r1/grant');
    expect(server.decided.single.$2, {
      'allow': [
        ['POST', 'https://a.b/1'],
        ['PUT', 'https://a.b/3'],
      ],
    });
    expect(find.text('Claude waits for you'), findsNothing);
    await close(tester);
  });

  testWidgets('all goes as one permission, none as a refusal', (tester) async {
    Json card() => hold(
      from: null,
      requests: [
        request(
          'r1',
          blocked: [
            ['POST', 'https://a.b/1'],
          ],
        ),
      ],
    );
    server.held = [card()];
    await show(tester);
    expect(find.text('About the whole text'), findsOneWidget);
    await press(tester, find.text('Allow the rest'));
    await press(tester, find.text('Send'));
    server.held = [card()];
    await news(tester);
    await press(tester, find.text('Deny the rest'));
    await press(tester, find.text('Send'));
    server.held = [
      hold(requests: [request('r2', reason: 'submit')]),
    ];
    await news(tester);
    expect(find.textContaining('sends a form: Zapisz'), findsOneWidget);
    await press(tester, find.text('Deny'));
    server.held = [
      hold(requests: [request('r3')]),
    ];
    await news(tester);
    await press(tester, find.text('Allow'));
    expect(server.decided.map((d) => (d.$1, d.$2.length)), [
      ('captures/r1/grant', 0),
      ('captures/r1/deny', 0),
      ('captures/r2/deny', 0),
      ('captures/r3/grant', 0),
    ]);
    await close(tester);
  });

  testWidgets('a refusal counts only while the request still waits', (
    tester,
  ) async {
    server
      ..held = [
        hold(requests: [request('r1')]),
      ]
      ..before = (path, _) =>
          path.endsWith('grant') ? reply({'error': 'profile-busy'}, 409) : null;
    await show(tester);
    await press(tester, find.text('Allow'));
    expect(find.text(DraftNotice.profileBusy.text), findsOneWidget);
    expect(find.text('Claude waits for you'), findsOneWidget);
    final answers = tester.widget<HeldCard>(find.byType(HeldCard)).answers;
    expect(answers.refusalOf('r1'), 'profile-busy');
    ScaffoldMessenger.of(tester.element(find.text('Claude waits for you')))
        .removeCurrentSnackBar();
    // He decided on the PC meanwhile.
    server.before = (path, _) {
      if (!path.endsWith('grant')) return null;
      server.held = [];
      return reply({'error': 'not-pending'}, 409);
    };
    await press(tester, find.text('Allow'));
    expect(find.byType(SnackBar), findsNothing);
    expect(find.text('Claude waits for you'), findsNothing);
    await close(tester);
  });

  testWidgets('a login happens on the PC', (tester) async {
    server.held = [
      hold(login: ['https://panel.x.pl']),
    ];
    await show(tester);
    const open = 'Open the login window on your PC';
    await tap(tester, open);
    expect(server.logins, ['https://panel.x.pl']);
    expect(find.text(DraftNotice.loginOpen.text), findsOneWidget);
    expect(find.textContaining('in the window on your PC'), findsOneWidget);
    // The window closed without a login.
    server.held = [
      hold(login: ['https://panel.x.pl'], tries: 1),
    ];
    await news(tester);
    expect(find.textContaining('needs you logged in'), findsOneWidget);
    server.onRetry = () => server.held = [hold(busy: true, tries: 2)];
    await tap(tester, 'Try again');
    expect(find.textContaining('Another screenshot runs'), findsOneWidget);
    await close(tester);
  });

  testWidgets('failed screenshots can be tried again or let go', (
    tester,
  ) async {
    server.held = [
      hold(
        failed: [
          {'key': 'menu', 'reason': 'timeout'},
        ],
      ),
    ];
    await show(tester);
    expect(find.textContaining('menu (timeout)'), findsOneWidget);
    server.before = (path, body) => body.containsKey('retry')
        ? reply({'error': 'profile-busy'}, 409)
        : null;
    await tap(tester, 'Try again');
    expect(find.text(DraftNotice.profileBusy.text), findsOneWidget);
    server.before = null;
    await tap(tester, 'Do without this answer');
    expect(find.text('Claude waits for you'), findsNothing);
    expect(server.held, isEmpty);
    await close(tester);
  });

  testWidgets('says what became of an answer that waited', (tester) async {
    await show(tester);
    for (final (result, notice) in [
      ({'proposal': 1, 'partial': false}, DraftNotice.landed),
      ({'proposal': 1, 'partial': true}, DraftNotice.shotMissing),
      ({'outcome': 'stale'}, DraftNotice.dropped),
    ]) {
      server.released = [
        {'id': 'h1', 'kind': 'proposal', ...result},
      ];
      await news(tester);
      expect(find.text(notice.text), findsOneWidget);
      expect(server.released, isEmpty);
    }
    await close(tester);
  });

  testWidgets('leads to what a rewrite waits for', (tester) async {
    await show(tester, size: const Size(400, 500));
    server.before = (path, _) {
      if (!path.endsWith('propose')) return null;
      server.held = [
        hold(requests: [request('r1')]),
      ];
      return reply({'held': server.held.first}, 202);
    };
    await say(tester, 'Let Claude rewrite', 'with a picture');
    expect(find.text(DraftNotice.held.text), findsOneWidget);
    expect(find.text('Claude waits for you').hitTestable(), findsOneWidget);
    // Somebody decided it on the PC.
    server.held = [];
    await news(tester);
    expect(find.text('Claude waits for you'), findsNothing);
    await close(tester);
  });

  testWidgets('a lost connection leaves all as it is', (tester) async {
    server
      ..held = [
        hold(requests: [request('r1')]),
      ]
      ..before = (path, _) => path.endsWith('shot') ? throw off : null;
    await show(tester);
    expect(
      find.byTooltip('Your PC does not answer: the picture is there'),
      findsOneWidget,
    );
    server.before = (path, _) => path.endsWith('held') ? throw off : null;
    await news(tester);
    expect(find.text('Claude waits for you'), findsOneWidget);
    await close(tester);
  });
}
