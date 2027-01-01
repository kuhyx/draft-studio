import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/draft_text.dart';
import 'package:draft_studio_app/src/graft_layout.dart';
import 'package:material_ui/material_ui.dart';
import 'package:design_system/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'support/draft_kit.dart';
import 'support/page.dart';
import 'support/pictures.dart';

/// The glyph of the mark number [id].
Finder glyph(int id) => find.byKey(Key('signal-$id'));

/// What paints the place of the mark number [id].
Finder place(int id) =>
    find.descendant(of: glyph(id), matching: find.byType(CustomPaint)).first;

/// The boxes that the mark number [id] paints, in their order.
List<({Rect box, Paint paint})> drawn(WidgetTester tester, int id) {
  final canvas = TestRecordingCanvas();
  tester
      .widget<CustomPaint>(place(id))
      .painter!
      .paint(canvas, const Size(32, 28));
  return [
    for (final call in canvas.invocations)
      if (call.invocation.positionalArguments case [
        final RRect box,
        final Paint paint,
      ])
        (box: box.outerRect, paint: paint),
  ];
}

IconData? iconOf(WidgetTester tester, int id) => tester
    .widget<Icon>(find.descendant(of: glyph(id), matching: find.byType(Icon)))
    .icon;

double opacityOf(WidgetTester tester, int id) => tester
    .widget<Opacity>(
      find.descendant(of: glyph(id), matching: find.byType(Opacity)),
    )
    .opacity;

/// A draft whose server answers [answer] to a request for other words.
DraftKit answering(WidgetTester tester, Object? answer) =>
    DraftKit(tester, answers: {'/api/drafts/a/propose': (_) => answer});

Future<void> rewrite(DraftKit kit) async {
  await kit.editor.session.rewrite('shorter', selection: (4, 7));
  await kit.tester.pump();
}

void main() {
  for (final (name, answer, kind, icon)
      in <(String, Object, SignalKind, IconData)>[
        (
          'a cut picture',
          {
            'proposal': 1,
            'stripped': ['assets/a.png'],
          },
          SignalKind.stripped,
          Icons.image_not_supported_outlined,
        ),
        (
          'an answer over another proposal',
          {'outcome': 'overlap'},
          SignalKind.overlap,
          Icons.close,
        ),
        (
          'a revision of a rejected proposal',
          {'outcome': 'gone'},
          SignalKind.gone,
          Icons.close,
        ),
        (
          'a failed request',
          http.Response('{"error": "claude"}', 502),
          SignalKind.failed,
          Icons.error_outline,
        ),
      ]) {
    testWidgets('$name marks the place and then goes', (tester) async {
      final kit = answering(tester, answer);
      await kit.open();
      await rewrite(kit);
      final signal = kit.editor.session.signals.value.single;
      expect((signal.kind, signal.start, signal.end), (kind, 4, 7));
      expect(iconOf(tester, signal.id), icon);
      // A tint and the 2 px ring around it.
      await tester.pump(const Duration(milliseconds: 600));
      expect(
        place(signal.id),
        paints
          ..rrect(style: PaintingStyle.fill)
          ..rrect(style: PaintingStyle.stroke, strokeWidth: 2),
      );
      await tester.pump(
        kind == SignalKind.failed ? Signals.failedShown : Signals.shown,
      );
      await tester.pump();
      expect(glyph(signal.id), findsNothing);
      await kit.close();
    });
  }

  testWidgets('the tint and the glyph fade over the time of the mark', (
    tester,
  ) async {
    final kit = DraftKit(tester);
    await kit.open();
    kit.editor.session.signals.pulse(SignalKind.gone, (0, 3));
    await tester.pump();
    final color = tester.element(glyph(0));
    expect(color, isNotNull);
    double alpha() => drawn(tester, 0).first.paint.color.a;

    expect(opacityOf(tester, 0), 0);
    await tester.pump(const Duration(milliseconds: 1200));
    expect(opacityOf(tester, 0), 1);
    expect(alpha(), closeTo(0.22, 0.01));
    await tester.pump(const Duration(milliseconds: 960));
    expect(opacityOf(tester, 0), lessThan(1));
    expect(alpha(), inExclusiveRange(0.01, 0.2));
    await tester.pump(const Duration(seconds: 1));
    expect(glyph(0), findsNothing);
    await kit.close();
  });

  testWidgets('each line has one ring, also round another mark; a '
      'picture and an empty line have none', (tester) async {
    final black = await png(tester, 60, 40);
    final kit = DraftKit(
      tester,
      text:
          'one two three\n'
          '![a cat](assets/cat.png)\n'
          '\n'
          'and more words',
      answers: {
        '/api/drafts/a/assets/cat.png': (_) => http.Response.bytes(black, 200),
      },
    );
    await kit.open();
    await decode(kit);
    final picture = tester.getRect(find.byType(Image));
    expect(picture.size, const Size(60, 40));
    // The first mark stands behind "two", inside of the second one.
    kit.editor.session.signals
      ..pulse(SignalKind.gone, (4, 7))
      ..pulse(SignalKind.gone, (0, kit.body.length));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    final letters = tester
        .renderObject<RenderGraftLayout>(find.byType(GraftLayout))
        .letters!;
    final all = letters.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: kit.shown.text.length),
    );
    final glyphPlace = tester.getTopLeft(place(1));
    final shown = drawn(tester, 1);
    final rings = [
      for (final one in shown)
        if (one.paint.style == PaintingStyle.stroke) one.box.shift(glyphPlace),
    ];
    expect(shown, hasLength(2 * rings.length));
    // The words before the first mark, its glyph, and the words behind it.
    final first = [
      for (final one in all)
        if (one.bottom == all.first.bottom) one,
    ];
    expect(first, hasLength(3));
    expect(rings[0].width, greaterThan(first.last.right - first.first.left));
    // The first line, the words that name the picture, and the last line.
    expect(rings, hasLength(3));
    expect(rings[0].bottom, lessThan(rings[1].center.dy));
    expect(rings[1].bottom, lessThan(picture.center.dy));
    expect(rings[2].top, greaterThan(picture.bottom));
    await kit.close();
  });

  testWidgets('with reduced motion both stand still, without the ring', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final kit = DraftKit(tester);
    await kit.open();
    kit.editor.session.signals.pulse(SignalKind.stripped, (0, 3));
    await tester.pump();
    expect(
      find.descendant(of: glyph(0), matching: find.byType(Opacity)),
      findsNothing,
    );
    await tester.pump(const Duration(seconds: 2));
    expect(place(0), paints..rrect(style: PaintingStyle.fill));
    expect(
      place(0),
      isNot(paints..rrect(style: PaintingStyle.stroke, strokeWidth: 2)),
    );
    // The mark at full strength holds WCAG 2.2 AAA.
    await expectWcagAaa(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(glyph(0), findsNothing);
    await kit.close();
  });

  testWidgets('a place with no letters has only the glyph; a mark keeps '
      'its time when another comes before it', (tester) async {
    final kit = DraftKit(tester);
    await kit.open();
    kit.editor.session.signals.pulse(SignalKind.gone, (8, 8));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1200));
    // The pill paints a box of its own; the place painter paints none.
    expect(drawn(tester, 0), isEmpty);
    kit.editor.session.signals.pulse(SignalKind.gone, (0, 3));
    await tester.pump();
    expect(opacityOf(tester, 0), 1);
    expect(opacityOf(tester, 1), 0);
    expect(find.byType(DraftText), findsOneWidget);
    await kit.close();
  });

  testWidgets('a first text that lost a picture is marked as a whole', (
    tester,
  ) async {
    Map<String, Object?> draft(String phase, String text) => {
      'meta': {
        'id': 'a',
        'kind': 'text',
        'version': phase == 'brief' ? 1 : 2,
        'to': '',
        'subject': '',
        'lang': '',
        'phase': phase,
        'brief': '',
        'intake': <Object?>[],
        'asks': <Object?>[],
      },
      'text': text,
      'claude': <Object?>[],
      'approved': false,
      'proposals': <Object?>[],
      'holds': <Object?>[],
    };
    var written = false;
    final kit = DraftKit(
      tester,
      answers: {
        '/api/open': (_) =>
            written ? draft('editing', 'first text') : draft('brief', ''),
        '/api/drafts/a': (_) => draft('editing', 'first text'),
        '/api/drafts/a/brief': (_) {
          written = true;
          return {
            'stripped': ['assets/a.png'],
          };
        },
      },
    );
    await pumpPage(
      tester,
      browser: kit.browser,
      server: kit.server,
      at: '/d/?id=a',
    );
    await kit.settle();
    await kit.editor.session.sendBrief('a note');
    await kit.settle();
    final signal = kit.editor.session.signals.value.single;
    expect(signal.kind, SignalKind.stripped);
    expect((signal.start, signal.end), (0, kit.body.length));
    await kit.close();
  });

  testWidgets('a first text that waited and lost a picture is marked too', (
    tester,
  ) async {
    var looks = 0;
    var waits = 1;
    late final DraftKit kit;
    kit = DraftKit(
      tester,
      answers: {
        '/api/open': (_) => {
          ...kit.state,
          'holds': [if (waits > 0) 'h1'],
        },
        // As the server does: what the page collected is gone from then on.
        '/api/drafts/a/held': (request) => request.method == 'POST'
            ? {'collected': waits = 0}
            : waits == 0
            ? {'held': <Object?>[], 'released': <Object?>[]}
            : looks++ == 0
            ? {
                'held': [
                  {
                    'id': 'h1',
                    'kind': 'draft',
                    'requests': <Object?>[],
                    'login': <Object?>[],
                    'busy': false,
                    'tries': 0,
                    'failed': <Object?>[],
                  },
                ],
                'released': <Object?>[],
              }
            : {
                'held': <Object?>[],
                'released': [
                  {
                    'id': 'h1',
                    'stripped': ['assets/a.png'],
                  },
                ],
              },
      },
    );
    await kit.open();
    for (var i = 0; i < 40 && kit.editor.session.signals.value.isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    await kit.settle();
    final signal = kit.editor.session.signals.value.single;
    expect(signal.kind, SignalKind.stripped);
    expect((signal.start, signal.end), (0, kit.body.length));
    await kit.close();
  });
}
