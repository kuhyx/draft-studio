import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'draft_kit.dart';

/// A black picture of [width] by [height] pixels.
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
