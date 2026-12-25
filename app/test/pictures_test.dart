import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/browser.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'support/draft_kit.dart';
import 'support/page.dart';

const String asset = '/api/drafts/a/assets';

({String name, String type, Uint8List bytes}) file(
  String name, {
  String type = 'image/png',
  int size = 3,
}) => (name: name, type: type, bytes: Uint8List(size));

/// A draft with [text] whose server stores each picture under its own name,
/// and refuses one called `bad.png`.
DraftKit taking(
  WidgetTester tester, {
  String text = 'one two three',
  Map<String, Answer> answers = const {},
}) => DraftKit(
  tester,
  text: text,
  answers: {
    asset: (request) {
      final name = (jsonDecode(request.body) as Map)['name'] as String;
      return name == 'bad.png'
          ? http.Response('{"error": "bad-image"}', 400)
          : {'name': name};
    },
    ...answers,
  },
);

Future<void> give(
  DraftKit kit,
  List<({String name, String type, Uint8List bytes})> files, {
  Offset? at,
}) async {
  kit.browser.incoming.add(
    IncomingFiles(files, at: at == null ? null : (x: at.dx, y: at.dy)),
  );
  await kit.settle();
}

/// Where the letter before [at] of the draft lies on the page.
Offset spotOf(DraftKit kit, int at) {
  final editable = kit.tester
      .state<EditableTextState>(
        find.descendant(of: kit.field, matching: find.byType(EditableText)),
      )
      .renderEditable;
  final caret = editable.getLocalRectForCaret(
    TextPosition(offset: kit.shown.toField(at)),
  );
  return editable.localToGlobal(caret.center);
}

Future<Uint8List> png(WidgetTester tester, int width, int height) async {
  final bytes = await tester.runAsync(() async {
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawPaint(Paint());
    final image = await recorder.endRecording().toImage(width, height);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List();
  });
  return bytes!;
}

/// Lets the engine decode the pictures on the page.
Future<void> decode(DraftKit kit) async {
  for (var i = 0; i < 3; i++) {
    await kit.tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await kit.settle();
  }
}

final Finder missing = find.bySemanticsIdentifier('missingImage');

void main() {
  testWidgets('a picture shows under its line, never wider than the column', (
    tester,
  ) async {
    final wide = await png(tester, 2000, 100);
    final kit = taking(
      tester,
      text: '![a cat](assets/wide.png) here\nand more',
      answers: {'$asset/wide.png': (_) => http.Response.bytes(wide, 200)},
    );
    await kit.open();
    await decode(kit);
    final picture = tester.getRect(find.byType(Image));
    final column = tester.getRect(kit.field);
    expect(tester.widget<Image>(find.byType(Image)).semanticLabel, 'a cat');
    expect(picture.width, closeTo(column.width, 0.5));
    expect(picture.height, closeTo(column.width / 20, 0.5));
    expect(picture.top, greaterThan(spotOf(kit, 0).dy));
    expect(picture.bottom, lessThan(spotOf(kit, kit.body.length).dy));
    expect(missing, findsNothing);
    await kit.close();
  });

  for (final (what, name, answers) in <(String, String, Map<String, Answer>)>[
    ('a name that the server can never store', '../x.svg', const {}),
    (
      'a picture that the draft does not have',
      'gone.png',
      {'$asset/gone.png': (_) => http.Response('{"error": "not-found"}', 404)},
    ),
    (
      'bytes that are no picture',
      'junk.png',
      {
        '$asset/junk.png': (_) => http.Response.bytes([1, 2, 3], 200),
      },
    ),
    (
      'a picture that the server cannot give',
      'late.png',
      {'$asset/late.png': (_) => http.Response('{"error": "server"}', 500)},
    ),
  ]) {
    testWidgets('$what shows as a red missing frame', (tester) async {
      final kit = taking(
        tester,
        text: 'x\n![](assets/$name)',
        answers: answers,
      );
      await kit.open();
      await decode(kit);
      expect(missing, findsOneWidget);
      expect(tester.getSize(missing), const Size(192, 96));
      expect(
        find.descendant(of: missing, matching: find.byType(CustomPaint)).first,
        paints
          ..rrect()
          ..path(style: PaintingStyle.stroke, strokeWidth: 2),
      );
      // Frames stay as they are while he types.
      await kit.select(0);
      await kit.write('y');
      expect(missing, findsOneWidget);
      // The frame takes the colours of the dark look.
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(seconds: 1));
      await kit.close();
    });
  }

  testWidgets('nothing shows while a picture is on its way', (tester) async {
    final late = Completer<void>();
    final kit = taking(tester, text: '![](assets/slow.png)');
    kit.server.hold = (path) => path.endsWith('slow.png') ? late.future : null;
    await kit.open();
    expect(find.byType(Image), findsNothing);
    expect(missing, findsNothing);
    late.complete();
    await kit.close();
  });

  testWidgets('a paste puts pictures at the cursor, as one step to undo', (
    tester,
  ) async {
    final kit = taking(tester);
    await kit.open();
    await kit.select(3);
    await give(kit, [
      file('a.png'),
      file('note.txt', type: 'text/plain'),
      file('b.png', type: 'image/webp'),
    ]);
    expect(kit.body, 'one\n![](assets/a.png)\n![](assets/b.png)\n two three');
    expect(kit.shown.caret, kit.body.indexOf(' two'));
    kit.editor.undo();
    await kit.settle();
    expect(kit.body, 'one two three');
    await kit.close();
  });

  testWidgets('a paste without focus or without pictures is left alone', (
    tester,
  ) async {
    final kit = taking(tester);
    await kit.open();
    await give(kit, [file('a.png')]);
    await kit.select(3);
    await give(kit, [file('note.txt', type: 'text/plain')]);
    expect(kit.body, 'one two three');
    expect(kit.editor.status.value.code, isEmpty);
    await kit.close();
  });

  testWidgets('a drop without pictures says bad-image', (tester) async {
    final kit = taking(tester);
    await kit.open();
    await give(kit, [file('a.txt', type: 'text/plain')], at: Offset.zero);
    expect(kit.editor.status.value.code, 'bad-image');
    expect(kit.body, 'one two three');
    await kit.close();
  });

  testWidgets('a picture too large for the server says too-large', (
    tester,
  ) async {
    final kit = taking(tester);
    await kit.open();
    await kit.select(13);
    await give(kit, [file('big.png', size: maxPictureBytes + 1)]);
    expect(kit.editor.status.value.code, 'too-large');
    expect(kit.body, 'one two three');
    expect(kit.server.calls, isNot(contains('POST $asset')));
    await kit.close();
  });

  testWidgets('a file that fails is skipped and its error shows', (
    tester,
  ) async {
    final kit = taking(tester);
    await kit.open();
    await kit.select(13);
    await give(kit, [file('bad.png'), file('a.png')]);
    expect(kit.body, 'one two three\n![](assets/a.png)\n');
    expect(kit.shown.caret, kit.body.length);
    expect(kit.editor.status.value.code, 'bad-image');
    await kit.close();
  });

  testWidgets('a failure that the server did not name says server', (
    tester,
  ) async {
    final kit = taking(
      tester,
      answers: {asset: (_) => throw http.ClientException('cut')},
    );
    await kit.open();
    await kit.select(0);
    await give(kit, [file('a.png')]);
    expect(kit.editor.status.value.code, 'server');
    expect(kit.body, 'one two three');
    await kit.close();
  });

  testWidgets('the place moves along while he types', (tester) async {
    final sent = Completer<void>();
    final kit = taking(tester, text: 'one\ntwo');
    kit.server.hold = (path) => path == asset ? sent.future : null;
    await kit.open();
    await kit.select(3);
    await give(kit, [file('a.png')]);
    await kit.select(0);
    await kit.write('zero ');
    sent.complete();
    await kit.settle();
    expect(kit.body, 'zero one\n![](assets/a.png)\ntwo');
    await kit.close();
  });

  testWidgets('a drop goes to the letter under the pointer', (tester) async {
    final kit = taking(tester);
    await kit.open();
    await kit.select(13);
    await give(kit, [file('a.png')], at: spotOf(kit, 4));
    expect(kit.body, 'one \n![](assets/a.png)\ntwo three');
    await kit.close();
  });

  testWidgets('a drop beside the text goes to the cursor', (tester) async {
    final kit = taking(tester);
    await kit.open();
    await kit.select(3);
    await give(kit, [file('a.png')], at: const Offset(2, 2));
    expect(kit.body, 'one\n![](assets/a.png)\n two three');
    await kit.close();
  });
}
