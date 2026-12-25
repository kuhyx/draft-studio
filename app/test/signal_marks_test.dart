import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/draft_text.dart';
import 'package:draft_studio_app/src/icons.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'support/draft_kit.dart';
import 'support/page.dart';

/// The glyph of the mark number [id].
Finder glyph(int id) => find.byKey(Key('signal-$id'));

/// What paints the place of the mark number [id].
Finder place(int id) =>
    find.descendant(of: glyph(id), matching: find.byType(CustomPaint)).first;

String iconOf(WidgetTester tester, int id) => tester
    .widget<LineIcon>(
      find.descendant(of: glyph(id), matching: find.byType(LineIcon)),
    )
    .name;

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
      in <(String, Object, SignalKind, String)>[
        (
          'a cut picture',
          {
            'proposal': 1,
            'stripped': ['assets/a.png'],
          },
          SignalKind.stripped,
          'imageOff',
        ),
        (
          'an answer over another proposal',
          {'outcome': 'overlap'},
          SignalKind.overlap,
          'x',
        ),
        (
          'a revision of a rejected proposal',
          {'outcome': 'gone'},
          SignalKind.gone,
          'x',
        ),
        (
          'a failed request',
          http.Response('{"error": "claude"}', 502),
          SignalKind.failed,
          'alert',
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
    double alpha() {
      final canvas = TestRecordingCanvas();
      final painted = tester.widget<CustomPaint>(place(0));
      painted.painter!.paint(canvas, const Size(32, 28));
      final paint =
          canvas.invocations
                  .firstWhere(
                    (call) => call.invocation.memberName == #drawRRect,
                  )
                  .invocation
                  .positionalArguments[1]
              as Paint;
      return paint.color.a;
    }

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
    expect(place(0), isNot(paints..rrect()));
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
