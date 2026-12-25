/// Session cookies kept for at most 12 hours, private on disk.
library;

import 'dart:io';

import 'package:draft_studio_server/src/capture/cookiejar.dart';
import 'package:draft_studio_server/src/capture/errors.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/capture_fakes.dart';
import '../support/temp.dart';

const Json auth = {
  'name': 'auth',
  'value': 'v',
  'domain': 'x',
  'path': '/',
  'session': true,
  'size': 5,
};

void main() {
  test('session cookies are saved privately and restored', () async {
    var now = 1000.0;
    final jar = CookieJar(p.join(tempDir(), 'profile'), wall: () => now);
    expect(jar.exists(), isFalse);
    final cdp = FakeCdp();
    cdp.answers['Storage.getCookies'] = <String, Object?>{
      'cookies': <Object?>[
        auth,
        <String, Object?>{'name': 'lasting', 'session': false},
      ],
    };
    await jar.save(cdp);
    expect(jar.exists(), isTrue);
    expect(FileStat.statSync(jar.path).mode & 511, 384);
    now += 100;
    await jar.save(cdp);
    final entries = (readJson(jar.path)! as Json)['cookies']! as List;
    expect(entries, [
      {
        'seen': 1000.0,
        'cookie': {'name': 'auth', 'value': 'v', 'domain': 'x', 'path': '/'},
      },
    ]);
    expect(await jar.load(cdp), 1);
    expect(cdp.sent.last[0], 'Storage.setCookies');
    now += maxCookieAgeS;
    expect(await jar.load(cdp), 0);
  });

  test('junk counts as an empty jar', () async {
    final jar = CookieJar(tempDir());
    final cdp = FakeCdp();
    expect(await jar.load(cdp), 0);
    for (final junk in [
      '{',
      '[]',
      '{}',
      '{"cookies": 3}',
      '{"cookies": [1, {"cookie": 2, "seen": 1}, {"cookie": {}}]}',
    ]) {
      File(jar.path).writeAsStringSync(junk);
      expect(await jar.load(cdp), 0, reason: junk);
    }
  });

  test('a browser or a disk that fails is only logged', () async {
    final dir = tempDir();
    final jar = CookieJar(dir);
    final cdp = FakeCdp();
    cdp.answers['Storage.getCookies'] = ChromiumFailed('gone');
    await jar.save(cdp);
    expect(jar.exists(), isFalse);
    File(jar.path).writeAsStringSync(
      encode({
        'cookies': [
          {'seen': jar.wall(), 'cookie': auth},
        ],
      }),
    );
    cdp.answers['Storage.setCookies'] = ChromiumFailed('gone');
    expect(await jar.load(cdp), 0);
    // A folder where the jar should be: the rename fails.
    File(jar.path).deleteSync();
    Directory(p.join(jar.path, 'in')).createSync(recursive: true);
    cdp.answers['Storage.getCookies'] = <String, Object?>{};
    await jar.save(cdp);
    expect(File(p.setExtension(jar.path, '.tmp')).existsSync(), isFalse);
  });
}
