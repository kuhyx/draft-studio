/// Puts one widget of the page under test.
library;

import 'package:design_system/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:draft_studio_app/src/studio.dart';
import 'package:draft_studio_app/src/tips.dart';
import 'package:draft_studio_app/src/words.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_browser.dart';
import 'page.dart';

const Words words = Words(
  labels: {'go': 'Go on', 'error': 'Error', 'saved': 'Saved'},
  tips: {'go': 'go', 'ask': 'ask', 'error': 'error', 'uiLocale': 'language'},
  errors: {'server': 'The server failed.'},
);

/// The page around [child], with real words and a fake browser.
Future<(FakeBrowser, Studio)> host(
  WidgetTester tester,
  Widget child, {
  Size size = const Size(800, 600),
  Brightness brightness = Brightness.light,
  bool still = false,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);
  final browser = FakeBrowser();
  final studio = Studio(
    browser: browser,
    client: PageServer().client,
    go: (_) {},
  );
  addTearDown(studio.watch.close);
  await tester.pumpWidget(
    StudioScope(
      studio: studio,
      words: words,
      child: MaterialApp(
        theme: brightness == Brightness.light
            ? buildLightTheme()
            : buildDarkTheme(),
        builder: (context, page) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: still),
          child: TipLayer(child: page!),
        ),
        home: Scaffold(body: Center(child: child)),
      ),
    ),
  );
  return (browser, studio);
}

/// Takes the page down, so no timer of it stays.
Future<void> leave(WidgetTester tester, Studio studio) async {
  // Every state a test ends in holds WCAG 2.2 AAA.
  await expectWcagAaa(tester);
  await tester.pumpWidget(const SizedBox());
  studio.watch.close();
}

Finder bubble(String text) => find.text(text);

Future<TestGesture> mouse(WidgetTester tester) async {
  final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await pointer.addPointer(location: Offset.zero);
  addTearDown(pointer.removePointer);
  return pointer;
}
