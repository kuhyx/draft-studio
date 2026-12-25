/// The rarer turns of a held answer: retries of failed holds, walks that end
/// early, records that vanish under the sweep, and the login request.
library;

import 'dart:async';
import 'dart:io';

import 'package:draft_studio_server/src/detach.dart';
import 'package:draft_studio_server/src/heldsweep.dart' as heldsweep;
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/loginapi.dart' as loginapi;
import 'package:draft_studio_server/src/loginwin.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/held_rig.dart';

/// A login window kuhy never closes.
class _Open implements Window {
  @override
  Future<int?> poll() async => null;

  @override
  Future<int> wait() => Completer<int>().future;
}

Json _shot(String key, String text) {
  final aim = <String, Object?>{
    'text': text,
    'role': '',
    'within': '',
    'nth': 0,
  };
  return {
    'key': key,
    'walk': 'w',
    'fresh': false,
    'url': url,
    'steps': <Object?>[],
    'highlight': aim,
    'alt': key,
  };
}

void main() {
  late Rig rig;
  setUp(() => rig = Rig());

  String recPath(String did, Json h) =>
      p.join(rig.data, 'drafts', did, 'held', '${h['id']}.json');

  void edit(String did, Json h, Json slot) {
    final rec = readJson(recPath(did, h))! as Json;
    ((rec['shots']! as Json)['shot-1']! as Json).addAll(slot);
    writeJson(recPath(did, h), rec);
  }

  void walk() => rig.claude.onRewrite = () => {
    'replacement': 'Krok.\n\n[[[IMG:a]]]\n\n[[[IMG:b]]]',
    'captures': [
      _shot('a', 'Zapisz'),
      _shot('b', 'Zapisz')
        ..['steps'] = <Object?>[
          <String, Object?>{'kind': 'click', 'text': 'Zapisz'},
        ],
    ],
  };

  test('a walk that runs lands every shot', () async {
    walk();
    rig.launcher.make = () => ShotPage(['Zapisz']);
    final did = rig.textDraft(save);
    final out = await rig.propose(did);
    expect(out['partial'], isFalse);
    expect('](assets/'.allMatches('${out['replacement']}'), hasLength(2));
  });

  test('a walk that ends early keeps its shot; a retry runs it all', () async {
    walk();
    rig.service.onCapture = () =>
        (200, <String, Object?>{'shots': <Object?>[]});
    final did = rig.textDraft(save);
    final view = (await rig.propose(did))['held']! as Json;
    expect(view['failed'], [
      {'key': 'a', 'reason': 'not-shot'},
      {'key': 'b', 'reason': 'not-shot'},
    ]);
    final listing = await rig.api.held(did, {'retry': view['id']});
    expect(((listing['held']! as List).single as Json)['tries'], 1);
  });

  test('a fix of one walk shot moves its neighbour with it', () async {
    walk();
    rig.claude.onFix = (c) => {
      ...c,
      'highlight': <String, Object?>{
        'text': 'Zapisz',
        'role': '',
        'within': 'Panel',
        'nth': 0,
      },
    };
    var tries = 0;
    rig.service.onCapture = () => tries++ == 0
        ? (422, <String, Object?>{'error': 'no-target', 'step': 0})
        : (502, <String, Object?>{'error': 'chromium-failed'});
    final did = rig.textDraft(save);
    final view = (await rig.propose(did))['held']! as Json;
    expect(view['failed'], hasLength(2));
    expect(tries, 2);
  });

  test('a stored shot that cannot be read any more is dropped', () async {
    final (did, h) = await rig.hold();
    edit(did, h, {
      'state': 'busy',
      'shot': <String, Object?>{'url': 5},
    });
    final listing = await rig.api.held(did, {'retry': h['id']});
    expect(((listing['held']! as List).single as Json)['failed'], hasLength(1));
  });

  test('an image line that fails the last gate releases without it', () async {
    final (did, h) = await rig.hold();
    edit(did, h, {
      'state': 'done',
      'md': '![a ![b](assets/x.png)](assets/y.png)',
    });
    await heldsweep.sweep(rig.api);
    final out = (await rig.releasedOf(did)).single;
    expect(out['replacement'], isNot(contains('assets/')));
  });

  test('a sweep goes on past a record that is broken or gone', () async {
    final (did, h) = await rig.hold();
    File(p.join(rig.data, 'captures', '${ridOf(h)}.json')).deleteSync();
    final rec = readJson(recPath(did, h))! as Json;
    writeJson(
      recPath(did, h),
      {...rec, 'shots': <String, Object?>{}}..remove('answer'),
    );
    await heldsweep.sweep(rig.api); // logged, not raised
    writeJson(recPath(did, h), rec);
    await heldsweep.sweep(rig.api); // a pruned request: nobody decided it
    expect(((await rig.heldOf(did)).single['failed']! as List).single, {
      'key': 'shot-1',
      'reason': 'expired',
    });
  });

  for (final whole in [false, true]) {
    test('a ${whole ? 'draft' : 'record'} gone mid-sweep is skipped', () async {
      final (first, a) = await rig.hold();
      final (second, b) = await rig.hold();
      edit(first, a, {'state': 'busy'});
      edit(second, b, {'state': 'busy'});
      var gone = false;
      rig.launcher.make = () {
        if (!gone) {
          gone = true;
          // Whichever is swept second disappears while the first runs.
          final busy = [(first, a), (second, b)].where((e) {
            final rec = readJson(recPath(e.$1, e.$2))! as Json;
            return rec['tries'] == null;
          }).single;
          if (whole) {
            rig.store.delete(busy.$1);
          } else {
            File(recPath(busy.$1, busy.$2)).deleteSync();
          }
        }
        return ShotPage(['Zapisz']);
      };
      await heldsweep.sweep(rig.api);
      expect(gone, isTrue);
    });
  }

  test('the login request opens a window only for a listed origin', () async {
    rig.launcher.make = () => ShotPage(['Zapisz'])..password = true;
    final (did, h) = await rig.hold();
    final windows = LoginWindows(
      rig.data,
      (_, _) async {},
      spawn: (_, _, _) async => throw const FileSystemException('no chromium'),
    );
    Future<(int, Object)> ask(String hid, Object? body) async {
      final (status, out) = await loginapi.handle(
        windows,
        rig.api.shots(),
        did,
        hid,
        body,
      );
      return (status, out as Object);
    }

    expect((await ask('0' * 16, null)).$1, 404);
    expect((await ask('${h['id']}', {'origin': 'https://x.example'})).$1, 400);
    final origin = (h['login']! as List).single;
    expect((await ask('${h['id']}', {'origin': origin})).$1, 502);
    for (final (spawn, status) in <(SpawnWindow, int)>[
      ((_, _, _) async => throw const DetachError('no unit'), 502),
      ((_, _, _) async => _Open(), 202),
    ]) {
      final other = LoginWindows(rig.data, (_, _) async {}, spawn: spawn);
      final (got, _) = await loginapi.handle(
        other,
        rig.api.shots(),
        did,
        '${h['id']}',
        {'origin': origin},
      );
      expect(got, status);
    }
  });
}
