import 'package:design_system/design_system.dart';
import 'package:design_system/testing.dart';
import 'package:draft_studio/draft_studio.dart';
import 'package:draft_studio/src/draft_text_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_server.dart';

/// A way to [server] that the test can close.
class FakeLink implements DraftLink {
  FakeLink(this.server);

  final FakeServer server;
  LinkState state = LinkState.open;
  int checks = 0;

  @override
  Future<LinkState> check() async {
    checks++;
    return state;
  }

  @override
  http.Client get client => server.client;

  @override
  Widget signInPage({required VoidCallback onOpen}) =>
      TextButton(onPressed: onOpen, child: const Text('Let me in'));
}

const seed = DraftSeed(
  key: 'a/b',
  text: 'one two three',
  to: 'x@y.z',
  subject: 'Hello',
);

late FakeServer server;
late FakeLink link;

Future<void> show(
  WidgetTester tester, {
  DraftSeed seed = seed,
  Size size = const Size(400, 1400),
}) => showView(
  tester,
  DraftStudioView(seed: seed, link: link),
  size: size,
);

Future<void> showView(
  WidgetTester tester,
  Widget view, {
  Size size = const Size(400, 1400),
}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildLightTheme(),
      darkTheme: buildDarkTheme(),
      home: Scaffold(body: view),
    ),
  );
  await tester.pumpAndSettle();
}

Finder field(String label) => find.widgetWithText(TextField, label);

DraftTextController controller(WidgetTester tester) =>
    tester.widget<TextField>(field('Text')).controller! as DraftTextController;

Future<void> tap(WidgetTester tester, String tip) async {
  await tester.ensureVisible(find.byTooltip(tip));
  await tester.tap(find.byTooltip(tip));
  await tester.pumpAndSettle();
}

/// Chooses [line] in the menu.
Future<void> more(WidgetTester tester, String line) async {
  await tap(tester, 'More');
  hideNotice(tester);
  await tester.pumpAndSettle();
  await expectWcagAaa(tester);
  await tester.tap(find.text(line));
  await tester.pumpAndSettle();
}

/// Writes to Claude: opens the bar with [tip], types [words], sends them.
Future<void> say(WidgetTester tester, String tip, String words) async {
  await tap(tester, tip);
  await tester.enterText(find.byType(TextField).last, words);
  await tap(tester, 'Send');
}

/// The styled parts of the text field.
List<(String, TextStyle?)> parts(WidgetTester tester) {
  final span = controller(
    tester,
  ).buildTextSpan(context: tester.element(field('Text')), withComposing: true);
  return [
    for (final child in span.children!.cast<TextSpan>())
      (child.text!, child.style),
  ];
}

/// Starts each test of a file with an empty device and a new server.
void setUpScreen() => setUp(() {
  SharedPreferences.setMockInitialValues({});
  server = FakeServer();
  link = FakeLink(server);
});

/// Drops the passing notice, if the test pumped a place for one.
void hideNotice(WidgetTester tester) {
  for (final element in find.byType(ScaffoldMessenger).evaluate()) {
    ((element as StatefulElement).state as ScaffoldMessengerState)
        .removeCurrentSnackBar();
  }
}

/// The timer of the next look for news must not outlive the test.
Future<void> close(WidgetTester tester) async {
  // A passing notice lies over the tools and keeps the ink of the theme it was
  // shown in (design_system showMark), so a theme switch here would misread it.
  hideNotice(tester);
  // Not pumpAndSettle: a test may end while Claude works.
  await tester.pump(const Duration(seconds: 1));
  // Every state a test ends in holds WCAG 2.2 AAA.
  await expectWcagAaa(tester);
  await tester.pumpWidget(const SizedBox());
  await tester.pumpAndSettle();
}
