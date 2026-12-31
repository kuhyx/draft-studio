import 'dart:ui' show SemanticsRole;

import 'package:design_system/design_system.dart';
import 'package:draft_studio/drawings.dart';
import 'package:draft_studio_app/src/app.dart';
import 'package:draft_studio_app/src/browser.dart';
import 'package:draft_studio_app/src/buttons.dart';
import 'package:draft_studio_app/src/router.dart';
import 'package:draft_studio_app/src/status.dart';
import 'package:draft_studio_app/src/tool_strip.dart';
import 'package:draft_studio_app/src/tips.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/widget_host.dart';

void main() {
  testWidgets('a button acts by click and by keyboard, off it does not', (
    tester,
  ) async {
    // Hover only shows where a mouse or a keyboard is in use.
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    addTearDown(
      () => FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.automatic,
    );
    var presses = 0;
    final (_, studio) = await host(
      tester,
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          LineButton(
            icon: 'check',
            label: 'go',
            autofocus: true,
            onPressed: () => presses++,
          ),
          const LineButton(icon: 'check', label: 'off', onPressed: null),
          LineButton(
            icon: 'check',
            label: 'down',
            look: LineButtonLook.primary,
            pressed: true,
            onPressed: () {},
          ),
          const LineButton(
            icon: 'check',
            label: 'busy',
            busy: true,
            tone: AppButtonTone.success,
            onPressed: null,
          ),
        ],
      ),
    );
    await tester.pump();
    await tester.tap(find.bySemanticsIdentifier('go'));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.tap(find.bySemanticsIdentifier('off'));
    expect(presses, 2);
    expect(find.byType(AppProgress), findsOneWidget);
    // The bar's role would make it a progress bar, no button any more.
    final busy = tester.getSemantics(find.bySemanticsIdentifier('busy'));
    expect(busy.getSemanticsData().role, SemanticsRole.none);
    expect(
      tester.getSemantics(find.bySemanticsIdentifier('go')),
      matchesSemantics(
        isButton: true,
        hasEnabledState: true,
        isEnabled: true,
        hasTapAction: true,
        hasFocusAction: true,
        isFocusable: true,
        isFocused: true,
        identifier: 'go',
        label: 'Go on',
      ),
    );
    final pointer = await mouse(tester);
    await pointer.moveTo(tester.getCenter(find.bySemanticsIdentifier('go')));
    await tester.pump(Tip.hoverAfter);
    await tester.pump();
    expect(bubble('go'), findsOneWidget);
    await leave(tester, studio);
  });

  testWidgets('a page is never removed: the address says which shows', (
    tester,
  ) async {
    final router = PlaceRouter((_, _) => const SizedBox());
    addTearDown(router.dispose);
    await tester.pumpWidget(
      MaterialApp.router(
        routerDelegate: router,
        routeInformationParser: const PlaceParser(),
      ),
    );
    final navigator = tester.widget<Navigator>(find.byType(Navigator));
    navigator.onDidRemovePage!(navigator.pages.single);
    expect(router.currentConfiguration.draft, isNull);
    final at = <({String name, String type, Uint8List bytes})>[];
    expect(IncomingFiles(at).at, isNull);
  });

  test('icons: every drawing is inside its field, unknown ones alert', () {
    expect(iconPath('no-such-icon').getBounds(), iconPath('alert').getBounds());
    expect(
      const IconPainter(
        'check',
        Color(0xFF000000),
      ).shouldRepaint(const IconPainter('check', Color(0xFF000000))),
      isFalse,
    );
    expect(
      const IconPainter(
        'check',
        Color(0xFF000000),
      ).shouldRepaint(const IconPainter('alert', Color(0xFF000000))),
      isTrue,
    );
  });

  test('icons: a command they do not use ends the reading', () {
    expect(() => pathOf('M1 1Q2 2 3 3'), throwsFormatException);
    expect(() => pathOf('M1 1h2z4'), throwsFormatException);
    iconPaths.values.forEach(pathOf);
  });

  testWidgets('the status slot shows each state; an error says why', (
    tester,
  ) async {
    final line = StatusLine();
    addTearDown(line.dispose);
    final (browser, studio) = await host(tester, StatusSlot(line));
    await tester.pump();
    expect(browser.marks['status'], 'saved');
    for (final (status, mark) in [
      (PageStatus.unsaved, 'unsaved'),
      (PageStatus.busy, 'busy'),
      (PageStatus.done, 'done'),
    ]) {
      line.value = status;
      await tester.pump(const Duration(milliseconds: 100));
      expect(browser.marks['status'], mark);
      expect(find.bySemanticsIdentifier('status-$mark'), findsOneWidget);
    }
    expect(await line.guard(() async {}), isTrue);
    expect(
      await line.guard(() async => throw const FormatException()),
      isFalse,
    );
    expect(line.value.code, 'server');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();
    expect(bubble('The server failed.'), findsOneWidget);
    await tester.pump(StatusSlot.errorFor);
    await tester.pump();
    expect(bubble('The server failed.'), findsNothing);

    // Under the pointer the sentence stays.
    line.fail('server');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final pointer = await mouse(tester);
    await pointer.moveTo(tester.getCenter(find.byType(StatusSlot)));
    await tester.pump(StatusSlot.errorFor);
    await tester.pump();
    expect(bubble('The server failed.'), findsOneWidget);
    await leave(tester, studio);
  });

  testWidgets(
    'the tool strip wraps on a phone and its button changes language',
    (tester) async {
      for (final size in const [Size(400, 800), Size(1000, 600)]) {
        final line = StatusLine();
        addTearDown(line.dispose);
        final (browser, studio) = await host(
          tester,
          ToolStrip(
            status: line,
            lead: [LineButton(icon: 'check', label: 'go', onPressed: () {})],
          ),
          size: size,
        );
        await tester.tap(find.bySemanticsIdentifier('uiLocale'));
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 10));
        }
        expect(browser.stored.values, contains(isNotEmpty));
        expect(studio.words.value.tag, isNotEmpty);
        await leave(tester, studio);
      }
    },
  );

  testWidgets('a very wide screen draws larger', (tester) async {
    for (final (width, scale) in const [(1200.0, 1), (2500.0, 1.5)]) {
      await _scaled(tester, width, scale.toDouble());
    }
    await _scaled(tester, 3200, 2);
  });
}

Future<void> _scaled(WidgetTester tester, double width, double scale) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = Size(width, 900);
  addTearDown(tester.view.reset);
  late Size seen;
  await tester.pumpWidget(
    MediaQuery.fromView(
      view: tester.view,
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: BigScreen(
          child: Builder(
            builder: (context) {
              seen = MediaQuery.sizeOf(context);
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    ),
  );
  expect(seen, Size(width, 900) / scale);
}
