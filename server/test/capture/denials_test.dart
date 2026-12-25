// Denials kept per draft until cleared; the service half is in
// service_kept_denials_test.dart.
import 'dart:io';

import 'package:draft_studio_server/src/capture/denials.dart';
import 'package:draft_studio_server/src/capture/spec.dart';
import 'package:draft_studio_server/src/capture/volatile.dart';
import 'package:draft_studio_server/src/errors.dart';
import 'package:draft_studio_server/src/store.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../support/temp.dart';

const Request chat = ('POST', 'https://r/request');
const Request preChat = ('OPTIONS', 'https://r/request');
const Request save = ('POST', 'https://p/save');
const Request form = ('SUBMIT', 'https://p/f');

void main() {
  late Store store;
  late Denials denials;
  late String did;
  var bumps = 0;

  setUp(() {
    store = tempStore();
    denials = Denials(store);
    did = store.create('text')['id']! as String;
    bumps = 0;
    final sub = store.feed.changes.listen((_) => bumps++);
    addTearDown(sub.cancel);
  });

  List<Object?> pairs() => [
    for (final row in denials.listing(did)['denials']! as List<Object?>)
      (row! as Map<String, Object?>)['request'],
  ];

  test('only changes are written and bump the feed', () {
    denials.add(did, [chat]);
    expect(bumps, 1);
    // Already denied, the twin too.
    denials.add(did, [preChat, chat]);
    expect(bumps, 1);
    expect(pairs(), [
      ['POST', chat.$2],
      ['OPTIONS', chat.$2],
    ]);
    final all = denials.denial(did).single;
    expect(all, const Denial(0, click: false, requests: [chat, preChat]));
    denials.lift(did, [('POST', 'https://other/x')]);
    expect(bumps, 1);
    denials.lift(did, [chat]);
    expect(denials.listing(did), {'denials': <Object>[]});
    expect(denials.denial(did), isEmpty);
    expect(bumps, 2);
  });

  test('what the same decision granted is not denied', () {
    denials.add(did, [chat], [preChat]);
    expect(pairs(), [
      ['POST', chat.$2],
    ]);
  });

  test('clear takes picked writes with their twins, or all', () {
    denials
      ..add(did, [chat])
      ..add(did, [save]);
    final out = denials.clear(did, {
      'clear': [
        ['post', chat.$2],
      ],
    });
    expect((out['denials']! as List<Object?>).length, 2);
    expect(pairs(), [
      ['POST', save.$2],
      ['OPTIONS', save.$2],
    ]);
    denials.add(did, [form]);
    expect(denials.clear(did, {'clear': 'all'}), {'denials': <Object>[]});
  });

  test('a bad clear is refused and changes nothing', () {
    denials.add(did, [preChat]);
    for (final body in <Object>[
      <String, Object?>{},
      {'clear': 'some'},
      {'clear': <Object>[]},
      {
        'clear': [
          ['POST'],
        ],
      },
      {
        'clear': [
          ['POST', 1],
        ],
      },
      <Object>[],
    ]) {
      expect(() => denials.clear(did, body), throwsA(isA<BadClear>()));
    }
    expect(pairs(), hasLength(1));
  });

  test('an unknown draft is not found', () {
    expect(() => denials.listing('nosuch'), throwsA(isA<DraftNotFound>()));
  });

  test('a malformed row raises and the file stays as it was', () {
    final file = File(p.join(store.dir(did), denialsFile))
      ..writeAsStringSync(
        '{"denials": [{"request": ["POST", "https://a/"], "denied": "x"}]}',
      );
    final before = file.readAsStringSync();
    expect(() => denials.listing(did), throwsA(isA<ValueError>()));
    expect(() => denials.add(did, [chat]), throwsA(isA<ValueError>()));
    expect(() => denials.lift(did, [chat]), throwsA(isA<ValueError>()));
    expect(file.readAsStringSync(), before);
  });
}
