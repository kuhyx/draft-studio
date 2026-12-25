import 'package:draft_studio_app/src/editor_scope.dart';
import 'package:draft_studio_app/src/held_cards.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_browser.dart';
import 'held_server.dart';
import 'page.dart';

/// Lets the calls and animations of the page run.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Opens the draft whose answers [fake] holds.
Future<Editor> showHeld(
  WidgetTester tester,
  HeldServer fake, {
  Size size = const Size(1280, 2000),
}) async {
  await pumpPage(
    tester,
    browser: FakeBrowser(),
    server: fake.server,
    at: '/d/?id=a',
    size: size,
  );
  await settle(tester);
  addTearDown(() => tester.pumpWidget(const SizedBox()));
  return tester.widget<HeldCards>(find.byType(HeldCards)).editor;
}

/// The widget with the key [key].
Finder byKey(String key) => find.byKey(Key(key));

/// Scrolls to [key] and taps it.
Future<void> tapKey(WidgetTester tester, String key) async {
  await tester.ensureVisible(byKey(key));
  await tester.pump();
  await tester.tap(byKey(key));
  await settle(tester);
}
