import 'dart:convert';
import 'dart:typed_data';

import 'package:draft_studio/src/draft_editor.dart';
import 'package:draft_studio/src/notice.dart';
import 'package:draft_studio/src/picture_refs.dart';
import 'package:draft_studio/src/picture_strip.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:material_ui/material_ui.dart';

import 'support/editor_screen.dart';
import 'support/fake_server.dart';

final Uint8List dot = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk'
  '+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

class FakePicker extends ImagePickerPlatform {
  XFile? file;
  PlatformException? error;

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async {
    expect(options.maxWidth, 1600);
    if (error case final error?) throw error;
    return file;
  }
}

/// Decodes the pictures: that needs real time.
Future<void> decode(WidgetTester tester) async {
  await tester.runAsync(() async {
    for (final image in find.byType(Image).evaluate()) {
      await precacheImage(
        (image.widget as Image).image,
        image,
        onError: (_, _) {},
      );
    }
  });
  await tester.pumpAndSettle();
}

void main() {
  late FakePicker picker;
  setUpScreen();
  setUp(() => ImagePickerPlatform.instance = picker = FakePicker());

  test('a picture gets a line of its own', () {
    expect(withPicture('', 0, 'a.png'), '![](assets/a.png)\n');
    expect(withPicture('ab', 1, 'a.png'), 'a\n![](assets/a.png)\nb');
    expect(withPicture('a\n\nb', 2, 'a.png'), 'a\n![](assets/a.png)\nb');
    expect(
      picturesIn(
        '![x](assets/a.png) ![](assets/b.gif) '
        '![y](assets/a.png) ![](http://c.png)',
      ),
      {'a.png', 'b.gif'},
    );
  });

  testWidgets('a chosen picture goes to the caret and shows', (tester) async {
    await show(tester);
    await more(tester, 'Picture');
    expect(server.assets, isEmpty);
    picker.file = XFile.fromData(dot, name: 'x.png', path: 'x.png');
    controller(tester).selection = const TextSelection.collapsed(offset: 4);
    await more(tester, 'Picture');
    await tester.pumpAndSettle(const Duration(seconds: 1));
    final name = server.assets.keys.single;
    expect(server.assets[name], dot);
    expect(server.text, 'one \n![](assets/$name)\ntwo three');
    expect(server.calls.where((call) => call.contains('/assets/')), isEmpty);
    await decode(tester);
    await tap(tester, 'Enlarge');
    expect(find.byType(InteractiveViewer), findsOneWidget);
    // Android has its own way back, so the viewer draws no button.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(InteractiveViewer), findsNothing);
    await close(tester);
  });

  testWidgets('says why a picture cannot be added', (tester) async {
    await show(tester);
    picker.error = PlatformException(code: 'no');
    await more(tester, 'Picture');
    expect(find.text(DraftNotice.failed.text), findsOneWidget);
    picker
      ..error = null
      ..file = XFile.fromData(Uint8List(maxPictureBytes + 1), path: 'x.png');
    await more(tester, 'Picture');
    expect(find.text(DraftNotice.tooLarge.text), findsOneWidget);
    picker.file = XFile.fromData(dot, path: 'x.png');
    server.before = (path, _) =>
        path.endsWith('assets') ? reply({'error': 'bad-image'}, 400) : null;
    await more(tester, 'Picture');
    expect(find.text(DraftNotice.badImage.text), findsOneWidget);
    server.before = (path, _) => path.endsWith('assets') ? reply(1) : null;
    await more(tester, 'Picture');
    expect(find.text(DraftNotice.failed.text), findsOneWidget);
    expect(server.text, 'one two three');
    await close(tester);
  });

  testWidgets('a missing picture shows as missing, never as another', (
    tester,
  ) async {
    await show(tester);
    server
      ..assets = {'broken.png': utf8.encode('no picture')}
      ..write(
        '![](assets/gone.png)\n![](assets/../x.png)\n![](assets/broken.png)',
      );
    await tester.pump(DraftEditor.every);
    await tester.pumpAndSettle();
    await decode(tester);
    expect(find.byTooltip('Missing'), findsNWidgets(3));
    expect(server.calls.where((call) => call.contains('x.png')), isEmpty);
    await close(tester);
  });

  testWidgets('fetches a picture again when the PC is back', (tester) async {
    server
      ..version = 0
      ..text = 'see ![](assets/a.png)'
      ..assets = {'a.png': dot}
      ..propose(0, 3, 'look ![](assets/a.png)')
      ..before = (path, _) => path.contains('/assets/') ? throw off : null;
    await show(tester);
    // The pictures' own marks, not the one of the draft's state.
    final waits = find.descendant(
      of: find.byType(PictureThumb),
      matching: find.byTooltip('Offline'),
    );
    // Under the text, and in what Claude would change.
    expect(waits, findsNWidgets(2));
    server.before = (_, _) => throw off;
    await tester.pump(DraftEditor.every);
    await tester.pumpAndSettle();
    expect(waits, findsNWidgets(2));
    server.before = null;
    await tester.pump(DraftEditor.every);
    await tester.pumpAndSettle();
    await decode(tester);
    expect(waits, findsNothing);
    expect(find.byTooltip('Enlarge'), findsNWidgets(2));
    await close(tester);
  });
}
