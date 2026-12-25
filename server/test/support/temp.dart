/// Temp folders, an environment of its own and a store: every test gets its
/// own data dir, never the real one.
library;

import 'dart:io';

import 'package:draft_studio_server/src/env.dart';
import 'package:draft_studio_server/src/store.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// A folder that is removed when the test ends.
String tempDir() {
  final dir = Directory.systemTemp.createTempSync('ds-test');
  addTearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  return dir.path;
}

/// Points the data dir into a temp folder and chromium at nothing, and puts
/// [environment] back when the test ends. Call it in `setUp` or a test.
void ownEnvironment() {
  final before = {...environment};
  addTearDown(() {
    environment
      ..clear()
      ..addAll(before);
  });
  final tmp = tempDir();
  environment['DRAFT_STUDIO_CHROMIUM'] = p.join(tmp, 'no-chromium');
  environment['DRAFT_STUDIO_DATA'] = p.join(tmp, 'ds-data');
}

/// A store on its own temp data dir.
Store tempStore() => Store(p.join(tempDir(), 'data'));
