/// The two things the demo asks of the browser beyond the app's: a SHA-256
/// and the print dialog.
library;

import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// The SHA-256 of [bytes] in hex.
Future<String> sha256Hex(Uint8List bytes) async {
  final hash = await web.window.crypto.subtle
      .digest('SHA-256'.toJS, bytes.toJS)
      .toDart;
  return [
    for (final byte in (hash! as JSArrayBuffer).toDart.asUint8List())
      byte.toRadixString(16).padLeft(2, '0'),
  ].join();
}

/// Puts [html] in a hidden frame and opens the print dialog on it ("save as
/// PDF"); [title] is left on the body for the tests.
Future<void> printPage(String title, String html) async {
  web.document.querySelector('#print')?.remove();
  final frame = web.HTMLIFrameElement()
    ..id = 'print'
    ..style.cssText =
        'position:fixed;right:0;bottom:0;width:0;height:0;border:0';
  final loaded = frame.onLoad.first;
  frame.srcdoc = html.toJS;
  web.document.body!.append(frame);
  await loaded;
  frame.contentWindow!
    ..focus()
    ..print();
  web.document.body!.setAttribute('data-pdf', title);
}
