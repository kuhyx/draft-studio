import 'dart:convert';

import 'package:design_system/design_system.dart';
import 'package:draft_studio/drawings.dart';
import 'package:draft_studio_app/src/buttons.dart';
import 'package:draft_studio_app/src/tip_place.dart';
import 'package:draft_studio_app/src/tips.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/widget_host.dart';

void main() {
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

  test('tooltip placement, as the first page had it', () {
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
      'acceptAll',
      'rejectAll',
    });
  });
}
