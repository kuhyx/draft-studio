import 'package:design_system/design_system.dart';
import 'package:draft_studio/drawings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _page(Widget child, {bool still = false}) => MaterialApp(
  theme: buildDarkTheme(),
  builder: (context, page) => MediaQuery(
    data: MediaQuery.of(context).copyWith(disableAnimations: still),
    child: page!,
  ),
  home: Center(child: child),
);

void main() {
  group('a path', () {
    test('goes where absolute and relative commands say', () {
      expect(
        pathOf('M1 2 L5 2 H9 V8 Z').getBounds(),
        const Rect.fromLTRB(1, 2, 9, 8),
      );
      expect(
        pathOf('m1 2 4 0 h4 v6 z l1 0').getBounds(),
        const Rect.fromLTRB(1, 2, 9, 8),
      );
      expect(pathOf('O12 12 4').getBounds(), const Rect.fromLTRB(8, 8, 16, 16));
      final curves = pathOf('M0 0 A4 4 0 0 1 8 0 c0 2 2 4 4 4').getBounds();
      expect(curves.right, closeTo(12, 0.01));
      expect(curves.bottom, closeTo(4, 0.01));
    });

    test('with an unknown command is refused', () {
      expect(() => pathOf('M0 0 Q1 1 2 2'), throwsFormatException);
      expect(() => pathOf('M0 0 Z 5'), throwsFormatException);
    });

    test('of an unknown icon is the alert icon', () {
      expect(
        iconPath('no such icon').getBounds(),
        iconPath('alert').getBounds(),
      );
    });
  });

  testWidgets('an icon takes the colour around it, or its own', (tester) async {
    const red = Color(0xFFFF0000);
    const blue = Color(0xFF0000FF);
    await tester.pumpWidget(
      _page(
        const IconTheme(
          data: IconThemeData(color: red),
          child: Row(
            children: [
              LineIcon('check'),
              LineIcon('x', color: blue),
            ],
          ),
        ),
      ),
    );
    final icons = find.byType(LineIcon);
    expect(icons.first, paints..path(color: red));
    expect(icons.last, paints..path(color: blue));
    expect(tester.getSize(icons.first), const Size.square(20));
    const painter = IconPainter('x', red);
    expect(painter.shouldRepaint(const IconPainter('x', red)), isFalse);
    expect(painter.shouldRepaint(const IconPainter('x', blue)), isTrue);
  });

  for (final label in demoLabels) {
    testWidgets('the sample of $label moves to its end', (tester) async {
      await tester.pumpWidget(_page(TipDemo(label)));
      final paint = find.descendant(
        of: find.byType(TipDemo),
        matching: find.byType(CustomPaint),
      );
      DemoPainter painter() =>
          tester.widget<CustomPaint>(paint).painter! as DemoPainter;
      for (final wait in [0, 450, 300, 500]) {
        await tester.pump(Duration(milliseconds: wait));
        expect(paint, paints..rrect());
      }
      expect(painter().frame(0), isNot(painter().frame(1)));
      await tester.pumpWidget(_page(TipDemo(label), still: true));
      // The theme fades for a moment; a sample still in its loop never settles.
      await tester.pumpAndSettle();
      expect(painter().time.value, 1);
    });
  }

  testWidgets('a tip shows the sample over its word', (tester) async {
    await tester.pumpWidget(
      _page(
        const DemoTip(label: 'rewrite', word: 'Rewrite', child: Text('tap')),
        still: true,
      ),
    );
    await tester.longPress(find.text('tap'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Rewrite'), findsOneWidget);
    expect(find.byType(TipDemo), findsOneWidget);
    await tester.pumpAndSettle(const Duration(seconds: 2));
  });
}
