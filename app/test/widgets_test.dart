import 'dart:convert';

import 'package:design_system/design_system.dart';
import 'package:draft_studio_app/src/app.dart';
import 'package:draft_studio_app/src/browser.dart';
import 'package:draft_studio_app/src/buttons.dart';
import 'package:draft_studio_app/src/icon_paths.dart';
import 'package:draft_studio_app/src/icons.dart';
import 'package:draft_studio_app/src/router.dart';
import 'package:draft_studio_app/src/status.dart';
import 'package:draft_studio_app/src/studio.dart';
import 'package:draft_studio_app/src/studio_bar.dart';
import 'package:draft_studio_app/src/tip_demo.dart';
import 'package:draft_studio_app/src/tip_place.dart';
import 'package:draft_studio_app/src/tips.dart';
import 'package:draft_studio_app/src/words.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fake_browser.dart';
import 'support/page.dart';

const Words _words = Words(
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
      words: _words,
      child: MaterialApp(
        theme: brightness == Brightness.light
            ? ThemeData.light()
            : ThemeData.dark(),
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
            icon: 'spinner',
            label: 'busy',
            look: LineButtonLook.small,
            spin: true,
            color: Color(0xFF00FF00),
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
    expect(find.byType(Spinning), findsOneWidget);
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

  testWidgets('the bubble: hover, leave, escape, finger, scroll', (
    tester,
  ) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final (browser, studio) = await host(
      tester,
      ListView(
        controller: scroll,
        children: [
          const SizedBox(height: 100),
          Center(
            child: LineButton(icon: 'check', label: 'go', onPressed: () {}),
          ),
          const SizedBox(height: 2000),
        ],
      ),
    );
    final button = find.bySemanticsIdentifier('go');
    final layer = tester.state<TipLayerState>(find.byType(TipLayer));
    final pointer = await mouse(tester);

    await pointer.moveTo(tester.getCenter(button));
    await tester.pump(Tip.hoverAfter);
    await tester.pump();
    expect(bubble('go'), findsOneWidget);
    expect(layer.shown!.hovered, isTrue);
    final mark = jsonDecode(browser.marks['tip']!) as Map<String, Object?>;
    expect(mark['label'], 'go');
    expect(mark['demo'], isFalse);
    // Below the button.
    expect(mark['t']! as double, greaterThan(tester.getBottomLeft(button).dy));
    await pointer.moveTo(Offset.zero);
    await tester.pump();
    expect(bubble('go'), findsNothing);
    expect(browser.marks, isNot(contains('tip')));

    await pointer.moveTo(tester.getCenter(button));
    await tester.pump(Tip.hoverAfter);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(layer.shown, isNull);

    // A scroll hides the bubble of a mouse.
    await pointer.moveTo(Offset.zero);
    await pointer.moveTo(tester.getCenter(button));
    await tester.pump(Tip.hoverAfter);
    await tester.pump();
    scroll.jumpTo(10);
    await tester.pump();
    expect(layer.shown, isNull);
    await pointer.moveTo(Offset.zero);

    // A finger that stays names the button above it and does not press it.
    final finger = await tester.startGesture(tester.getCenter(button));
    await tester.pump(Tip.pressAfter + const Duration(milliseconds: 50));
    await tester.pump();
    expect(bubble('go'), findsOneWidget);
    expect(
      tester.getBottomLeft(bubble('go')).dy,
      lessThan(tester.getTopLeft(button).dy),
    );
    scroll.jumpTo(20);
    await tester.pump();
    expect(bubble('go'), findsOneWidget);
    await finger.up();
    await tester.pump();
    expect(bubble('go'), findsNothing);

    // The control goes away: so does its bubble.
    await pointer.moveTo(tester.getCenter(button));
    await tester.pump(Tip.hoverAfter);
    await tester.pump();
    scroll.jumpTo(1500);
    await tester.pump();
    await tester.pump();
    expect(layer.shown, isNull);
    await leave(tester, studio);
  });

  testWidgets('keyboard focus names a button; a demo moves in it', (
    tester,
  ) async {
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    addTearDown(
      () => FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.automatic,
    );
    final (browser, studio) = await host(
      tester,
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          LineButton(icon: 'ask', label: 'ask', above: true, onPressed: () {}),
          LineButton(icon: 'check', label: 'go', onPressed: () {}),
        ],
      ),
      brightness: Brightness.dark,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.pump();
    expect(find.byType(TipDemo), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 700));
    expect((jsonDecode(browser.marks['tip']!) as Map)['demo'], isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.pump();
    expect(find.byType(TipDemo), findsNothing);
    expect(bubble('go'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab, character: '\t');
    await tester.pumpWidget(const SizedBox());
    studio.watch.close();
  });

  testWidgets('every sample draws from start to end, or stands still', (
    tester,
  ) async {
    for (final still in [true, false]) {
      final (_, studio) = await host(
        tester,
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [for (final label in demoLabels) TipDemo(label)],
        ),
        still: still,
      );
      for (var i = 0; i < 16; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tester.hasRunningAnimations, !still);
      await leave(tester, studio);
    }
    final painter = DemoPainter(
      'change',
      const AlwaysStoppedAnimation(1),
      const ColorScheme.light(),
      // Any status colours do: only the frame is read.
      buildLightTheme().extension<AppStatusColors>()!,
    );
    expect(painter.frame(0).newWidth, 0);
    expect(painter.frame(1).newWidth, greaterThan(0));
    expect(painter.shouldRepaint(painter), isFalse);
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

  test('tooltip placement, as web/src/lib/tipPlace.test.ts has it', () {
    const view = Size(400, 800);
    const tip = Size(100, 40);
    Offset at(Rect target, {bool finger = false, Size size = tip}) =>
        placeTip(target, size, view, above: finger);
    const mid = Rect.fromLTRB(150, 100, 186, 136);
    expect(at(mid), const Offset(118, 142));
    expect(at(const Rect.fromLTRB(150, 760, 186, 796)).dy, 714);
    expect(
      at(const Rect.fromLTRB(150, 400, 186, 436), finger: true),
      const Offset(118, 354),
    );
    expect(at(const Rect.fromLTRB(10, 2, 46, 38), finger: true).dx, 52);
    expect(
      at(const Rect.fromLTRB(354, 2, 390, 38), finger: true),
      const Offset(248, 6),
    );
    const wide = Rect.fromLTRB(0, 0, 400, 36);
    expect(at(wide, finger: true).dy, 42);
    expect(at(const Rect.fromLTRB(0, 100, 20, 120)).dx, 6);
    expect(at(const Rect.fromLTRB(390, 100, 400, 120)).dx, 294);
    expect(
      at(const Rect.fromLTRB(0, 0, 400, 800), size: const Size(100, 900)).dy,
      6,
    );
    expect(demoLabels, {
      'ask',
      'rewrite',
      'change',
      'acceptHunk',
      'rejectHunk',
    });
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

  testWidgets('the bar wraps on a phone and its button changes language', (
    tester,
  ) async {
    for (final size in const [Size(400, 800), Size(1000, 600)]) {
      final line = StatusLine();
      addTearDown(line.dispose);
      final (browser, studio) = await host(
        tester,
        StudioBar(
          status: line,
          tools: [LineButton(icon: 'check', label: 'go', onPressed: () {})],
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
  });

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
