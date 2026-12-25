/// writeText: the rename commits, and a write that must last says so when it
/// cannot.
library;

import 'dart:io';

import 'package:draft_studio_server/src/atomic.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/temp.dart';

void main() {
  for (final sync in [false, true]) {
    test('replaces the file and leaves no temp file (sync: $sync)', () {
      final dir = tempDir();
      final path = p.join(dir, 'a.json');
      writeText(path, 'old', sync: sync);
      writeText(path, 'zażółć', sync: sync);
      expect(File(path).readAsStringSync(), 'zażółć');
      expect(Directory(dir).listSync(), hasLength(1));
    });
  }

  test('a folder that cannot be synced throws, only with sync', () {
    final dir = tempDir();
    final path = p.join(dir, 'a.json');
    // Writing and renaming work without the read bit, opening the folder for
    // its fsync does not.
    Process.runSync('chmod', ['300', dir]);
    addTearDown(() => Process.runSync('chmod', ['700', dir]));
    writeText(path, 'kept');
    expect(
      () => writeText(path, 'not promised', sync: true),
      throwsA(
        isA<FileSystemException>()
            .having((e) => e.message, 'message', startsWith('sync failed: '))
            .having((e) => e.path, 'path', dir),
      ),
    );
  });
}
