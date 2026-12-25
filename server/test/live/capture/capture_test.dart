/// Capture against real headless chromium: clicks, highlight pixels, blocked
/// POST, login, profile.
@Tags(['live'])
library;

import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'pngread.dart';
import 'support.dart';

void main() {
  final site = useSite();

  test('clicks wait and highlight', () async {
    final rig = newRig();
    final spec = {
      'url': '${site().base}/index.html',
      'name': 'domains',
      'steps': [
        {'click': 'Domeny'},
        {'wait': 'Lista domen'},
      ],
      'highlight': 'DNS',
    };
    final (status, body) = await rig.service.capture(rig.draft, spec);
    expect(status, 200, reason: '$body');
    final (width, height, red) = redPixels(asset(rig, body['asset']));
    expect((width, height), (2560, 1600));
    // Outline and arrow at device scale 2.
    expect(red, greaterThan(3000));
    final (again, plain) = await rig.service.capture(rig.draft, {
      ...spec,
      'name': 'plain',
      'highlight': null,
    });
    expect(again, 200, reason: '$plain');
    // The overlay was removed, and the page has no red.
    expect(redPixels(asset(rig, plain['asset'])).$3, 0);
  });

  test('a POST is blocked, then granted exactly once', () async {
    final rig = newRig();
    final spec = {
      'url': '${site().base}/index.html',
      'name': 'save',
      'steps': [
        {'click': 'Zapisz'},
      ],
      'highlight': 'Zapisz',
    };
    var (status, body) = await rig.service.capture(rig.draft, spec);
    expect((status, body['error']), (409, 'needs-permission'), reason: '$body');
    final req = requestOf(body);
    expect(
      (req['reason'], req['detail']),
      ('request', 'POST ${site().base}/api/save'),
    );
    expect(site().count('POST /api/save'), 0);
    final id = req['id']! as String;
    expect(redPixels(rig.service.pending.shot(id)).$3, greaterThan(3000));

    (status, body) = await rig.service.grant(id);
    expect(status, 200, reason: '$body');
    expect(site().count('POST /api/save'), 1);
    final (twice, refused) = await rig.service.grant(id);
    expect(twice, 409);
    expect(refused, {'error': 'not-pending'});

    (status, body) = await rig.service.capture(rig.draft, spec);
    expect(status, 409, reason: '$body');
    expect(requestOf(body)['reason'], 'request');
    expect(site().count('POST /api/save'), 1);
  });

  test('a login page is named', () async {
    final rig = newRig();
    final (status, body) = await rig.service.capture(rig.draft, {
      'url': '${site().base}/index.html',
      'name': 'acct',
      'steps': [
        {'click': 'Konto'},
      ],
    });
    expect(
      (status, body['error'], body['origin']),
      (409, 'login-required', site().base),
    );
  });

  test('cookies persist in the profile between captures', () async {
    final rig = newRig();
    Future<int> capture(String query, String expected) async {
      final (status, _) = await rig.service.capture(rig.draft, {
        'url': '${site().base}/session.html$query',
        'name': 's',
        'steps': [
          {'wait': expected},
        ],
      });
      return status;
    }

    expect(await capture('', 'Brak sesji'), 200);
    expect(await capture('?start', 'Sesja aktywna'), 200);
    // A new chromium process, the same profile.
    expect(await capture('', 'Sesja aktywna'), 200);
    expect(
      File(p.join(rig.profile, 'Default', 'Cookies')).existsSync(),
      isTrue,
    );
  });

  test('a profile held by another chromium is busy', () async {
    final rig = newRig();
    // Stands in for the headed login window (headless here: never a window).
    Directory(rig.profile).createSync(recursive: true);
    final holder = await Process.start(findChromium(), [
      '--headless=new',
      '--user-data-dir=${rig.profile}',
      'about:blank',
    ]);
    unawaited(holder.stdout.drain<void>());
    unawaited(holder.stderr.drain<void>());
    final spec = {'url': '${site().base}/index.html', 'name': 'busy'};
    try {
      final lock = p.join(rig.profile, 'SingletonLock');
      for (var i = 0; i < 200; i++) {
        if (FileSystemEntity.isLinkSync(lock)) break;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      final (status, body) = await rig.service.capture(rig.draft, spec);
      expect(status, 409);
      expect(body, {'error': 'profile-busy'});
    } finally {
      holder.kill();
      await holder.exitCode.timeout(const Duration(seconds: 10));
    }
    expect((await rig.service.capture(rig.draft, spec)).$1, 200);
  });
}
