/// Private capture folders and the pruning of spent requests.
library;

import 'dart:convert';
import 'dart:io';

import 'package:draft_studio_server/src/capture/private.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/temp.dart';

int mode(String path) => FileStat.statSync(path).mode & 4095;

void main() {
  test('a folder is created private and a looser one tightened', () {
    final dir = p.join(tempDir(), 'a', 'profile');
    ensurePrivate(dir);
    expect(mode(dir), privateMode);
    modeTool('chmod', ['755', dir]);
    ensurePrivate(dir);
    expect(mode(dir), privateMode);
  });

  test('a tool that fails throws', () {
    final file = File(p.join(tempDir(), 'f'))..writeAsStringSync('');
    expect(() => ensurePrivate(file.path), throwsA(isA<FileSystemException>()));
  });

  test('prune removes spent records, strays and temp files', () {
    final dir = tempDir();
    File file(String name) => File(p.join(dir, name));
    void record(String id, Object? content) {
      file('$id.json')
          .writeAsStringSync(content is String ? content : jsonEncode(content));
      file('$id.png').writeAsStringSync('png');
    }

    final live = 'a' * 16;
    final old = 'b' * 16;
    final denied = 'c' * 16;
    final junk = 'd' * 16;
    final kept = 'e' * 16;
    final undated = 'f' * 16;
    record(live, {'status': 'pending', 'created': 1000000});
    record(old, {'status': 'pending', 'created': 1});
    record(denied, {'status': 'denied', 'created': 1000000});
    record(junk, '{');
    record(kept, {'status': 'granted', 'created': 1});
    record(undated, {'status': 'pending'});
    final stray = file('${'0' * 16}.png')..writeAsStringSync('');
    final temp = file('.${'1' * 16}.tmp')..writeAsStringSync('');
    final other = file('notes.json')..writeAsStringSync('');
    expect(prune(dir, now: 1000001, keep: [kept]), 4);
    expect(file('$live.json').existsSync(), isTrue);
    expect(file('$live.png').existsSync(), isTrue);
    expect(file('$kept.json').existsSync(), isTrue);
    expect(file('$old.json').existsSync(), isFalse);
    expect(file('$old.png').existsSync(), isFalse);
    expect((stray.existsSync(), temp.existsSync()), (false, false));
    expect(other.existsSync(), isTrue);
    // Without `now` it is the wall clock: everything left is old.
    expect(prune(dir), 2);
    expect(prune(p.join(dir, 'none')), 0);
  });
}
