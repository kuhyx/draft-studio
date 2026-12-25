/// The screen and the files: viewport, touch, dark mode, upload, paste, drop.
library;

import 'dart:convert';

import 'package:draft_studio_server/src/json.dart';

import 'tab.dart';

/// A file a test gives to the page.
typedef GivenFile = ({String name, String type, List<int> bytes});

String _files(List<GivenFile> files) => jsonEncode([
  for (final file in files)
    {'name': file.name, 'type': file.type, 'data': base64Encode(file.bytes)},
]);

/// Emulation and files.
extension Device on Tab {
  /// Resizes; [mobile] also turns touch on.
  Future<void> viewport(int width, int height, {bool mobile = false}) async {
    await call('Emulation.setDeviceMetricsOverride', {
      'width': width,
      'height': height,
      'deviceScaleFactor': 1,
      'mobile': mobile,
    });
    await call('Emulation.setTouchEmulationEnabled', {
      'enabled': mobile,
      'maxTouchPoints': 5,
    });
  }

  /// `prefers-color-scheme`.
  Future<void> dark({bool on = true}) => call('Emulation.setEmulatedMedia', {
    'features': [
      {'name': 'prefers-color-scheme', 'value': on ? 'dark' : 'light'},
    ],
  });

  /// Pastes [files] into the focused element.
  Future<void> paste(List<GivenFile> files) =>
      js("window.__e2e.give('paste', ${_files(files)}, 0, 0)");

  /// Drops [files] at a point.
  Future<void> drop(List<GivenFile> files, double x, double y) =>
      js("window.__e2e.give('drop', ${_files(files)}, $x, $y)");

  /// Runs [open] (which opens the file chooser) and answers it with [paths].
  Future<void> choose(
    List<String> paths,
    Future<void> Function() open, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    int? node;
    cdp.on('Page.fileChooserOpened', (message) {
      node = (message['params']! as Json)['backendNodeId'] as int?;
    });
    await call('Page.setInterceptFileChooserDialog', {'enabled': true});
    await open();
    final until = DateTime.now().add(timeout);
    while (node == null) {
      if (DateTime.now().isAfter(until)) throw StateError('no file chooser');
      await js('1');
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    await call('DOM.setFileInputFiles', {
      'files': paths,
      'backendNodeId': node,
    });
    await call('Page.setInterceptFileChooserDialog', {'enabled': false});
  }
}
