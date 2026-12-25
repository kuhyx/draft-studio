import 'dart:io';

import 'package:draft_studio_server/src/env.dart';
import 'package:draft_studio_server/src/errors.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/store.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/temp.dart';

void main() {
  late Store store;
  setUp(() => store = tempStore());

  String create([String kind = 'text']) => store.create(kind)['id']! as String;
  String draftFile(String id, String name) =>
      p.join(store.root, 'drafts', id, name);
  Json meta(String id) => store.get(id)['meta']! as Json;
  String text(String id) => store.get(id)['text']! as String;
  List<Object?> kindsOf(String id) => [
    for (final h in store.history(id)) h['type'],
  ];

  test('the default data dir follows the environment', () {
    ownEnvironment();
    final tmp = tempDir();
    environment['DRAFT_STUDIO_DATA'] = p.join(tmp, 'x');
    expect(defaultDataDir(), p.join(tmp, 'x'));
    environment
      ..remove('DRAFT_STUDIO_DATA')
      ..remove('XDG_DATA_HOME')
      ..['HOME'] = tmp;
    expect(defaultDataDir(), p.join(tmp, '.local/share/draft-studio'));
    environment['XDG_DATA_HOME'] = p.join(tmp, 'xdg');
    expect(defaultDataDir(), p.join(tmp, 'xdg/draft-studio'));
  });

  test('create, list and open', () {
    final mail = create('mail');
    final other = create();
    expect({for (final d in store.listDrafts()) d['id']}, {mail, other});
    final state = store.get(mail);
    expect((state['meta']! as Json)['kind'], 'mail');
    expect(state['text'], '');
    expect(state['claude'], isEmpty);
    expect(File(draftFile(mail, 'draft.md')).readAsStringSync(), '');
    expect(() => store.create('poem'), throwsA(isA<ValueError>()));
  });

  test('the list is newest first', () {
    final old = create();
    final fresh = create();
    final path = draftFile(old, 'meta.json');
    final found = readJson(path)! as Json;
    File(path).writeAsStringSync(encodePretty({...found, 'updated': 1}));
    expect([for (final d in store.listDrafts()) d['id']], [fresh, old]);
  });

  test('a save writes markdown and history', () {
    final d = create();
    final patch = {
      'text': 'Hello',
      'claude': [
        [0, 5],
      ],
    };
    store
      ..save(d, patch)
      ..save(d, patch) // no-op
      ..save(d, {...patch, 'text': 'Hello you'});
    expect(File(draftFile(d, 'draft.md')).readAsStringSync(), 'Hello you');
    final versions = store.history(d);
    expect([for (final v in versions) v['v']], [0, 1, 2]);
    expect(versions.last['text'], 'Hello you');
  });

  test('a save sets the fields and refuses bad ones', () {
    final d = create('mail');
    store.save(d, {
      'to': 'a@b.c',
      'subject': 'Hi',
      'toAuthor': 'you',
      'subjectAuthor': 'you',
      'lang': 'pl',
      'brief': 'b',
      'intake': [
        {'q': 'x'},
      ],
    });
    final found = meta(d);
    expect(found['to'], 'a@b.c');
    expect(found['subject'], 'Hi');
    expect(found['subjectAuthor'], 'you');
    expect(found['lang'], 'pl');
    expect(found['intake'], [
      {'q': 'x'},
    ]);
    for (final bad in <Json>[
      {'subjectAuthor': 'robot'},
      {
        'claude': [
          [3, 1],
        ],
      },
      {'claude': 'nope'},
      {'text': 5},
      {'phase': 'approved'},
    ]) {
      expect(
        () => store.save(d, bad),
        throwsA(isA<ValueError>()),
        reason: '$bad',
      );
    }
  });

  test('a content change ends an approval', () {
    final d = create();
    store
      ..save(d, {'text': 'ok'})
      ..updateMeta(d, {
        'phase': 'approved',
        'approvedSha256': fileSha256(draftFile(d, 'draft.md')),
      });
    expect(store.get(d)['approved'], isTrue);
    store.save(d, {'lang': 'pl'});
    expect(meta(d)['phase'], 'approved');
    store.save(d, {'text': 'changed'});
    expect(meta(d)['phase'], 'editing');
    expect(meta(d), isNot(contains('approvedSha256')));
    expect(store.get(d)['approved'], isFalse);
  });

  test('a stale base is refused and the text stays', () {
    final d = create();
    expect((store.save(d, {'text': 'tab A'}, base: 0))['text'], 'tab A');
    expect(
      () => store.save(d, {'text': 'tab B'}, base: 0),
      throwsA(
        isA<StaleBase>()
            .having((e) => e.state['text'], 'text', 'tab A')
            .having((e) => '$e', 'message', 'stale'),
      ),
    );
    expect(text(d), 'tab A');
    expect(store.save(d, {'text': 'two'})['text'], 'two');
  });

  test('a save moves, drops and revives the proposals', () {
    final d = create();
    store.save(d, {'text': 'one two'});
    final path = draftFile(d, 'proposals.json');
    final one = {
      'id': 1,
      'rev': 1,
      'from': 4,
      'to': 7,
      'span': 'two',
      'replacement': '2',
    };
    File(path).writeAsStringSync(
      encodePretty({
        'seq': 2,
        'list': [one],
        'gone': <String, Object?>{},
      }),
    );
    final moved = store.save(d, {'text': 'a one two'});
    expect((moved['proposals']! as List).single, containsPair('from', 6));
    var bumps = 0;
    store.feed.changes.listen((_) => bumps++);
    final version = meta(d)['version'];
    final dropped = store.save(d, {
      'drop': [1],
    });
    expect(dropped['proposals'], isEmpty);
    expect((dropped['meta']! as Json)['version'], version);
    expect(bumps, 1);
    final back = store.save(d, {
      'revive': [
        {...one, 'from': 6, 'to': 9},
      ],
    });
    expect(back['proposals'], hasLength(1));
  });

  test('a restore appends a version', () {
    final d = create();
    store
      ..save(d, {'text': 'one', 'claude': <Object?>[]})
      ..save(d, {
        'text': 'two',
        'claude': [
          [0, 3],
        ],
      });
    expect(store.restore(d, 1)['text'], 'one');
    final versions = store.history(d);
    expect(versions.last['type'], 'restore');
    expect(versions.last['from'], 1);
    expect(versions, hasLength(4));
    expect(() => store.restore(d, 99), throwsA(isA<KeyError>()));
  });

  test('a restore of an identical version adds nothing', () {
    final d = create();
    store
      ..save(d, {'text': 'same'})
      ..restore(d, 1);
    expect(kindsOf(d), ['create', 'edit']);
  });

  test('an ask is saved in history and meta, once per job', () {
    final d = create();
    final ask = {'span': 'He', 'answer': 'because', 'job': 'j1'};
    final first = store.addAsk(d, ask);
    expect(store.addAsk(d, ask), first);
    expect(meta(d)['asks'], hasLength(1));
    store.addAsk(d, {'answer': 'no job'});
    expect(meta(d)['asks'], hasLength(2));
    expect(kindsOf(d).last, 'ask');
    expect(text(d), '');
  });

  test('log adds an event that is no version', () {
    final d = create();
    store.log(d, {'type': 'gmail'});
    expect(store.history(d).last, containsPair('type', 'gmail'));
    expect(store.history(d).last, contains('ts'));
  });

  test('delete moves the draft to the trash', () {
    final d = create();
    store
      ..save(d, {'text': 'keep me'})
      ..delete(d);
    expect(store.listDrafts(), isEmpty);
    final trashed = Directory(p.join(store.root, 'trash')).listSync().single;
    expect(
      File(p.join(trashed.path, 'draft.md')).readAsStringSync(),
      'keep me',
    );
    expect(() => store.get(d), throwsA(isA<DraftNotFound>()));
  });

  test('bad ids are refused', () {
    for (final bad in ['../etc', '', 'a/b', 'trash', 'missing00']) {
      expect(() => store.get(bad), throwsA(isA<DraftNotFound>()), reason: bad);
    }
  });

  test('the list skips broken drafts', () {
    final bad = create();
    Directory(p.join(store.root, 'drafts', 'junk')).createSync();
    File(draftFile(bad, 'meta.json')).writeAsStringSync('{bad');
    final binary = create();
    File(draftFile(binary, 'draft.md')).writeAsBytesSync([0xff, 0xfe]);
    expect(store.listDrafts(), isEmpty);
  });

  test('CRLF is read as LF and U+2028 survives the history', () {
    final d = create();
    File(draftFile(d, 'draft.md')).writeAsStringSync('a\r\nb\rc');
    expect(text(d), 'a\nb\nc');
    store.save(d, {'text': 'x\u2028y\u0085z'});
    expect(store.history(d).last['text'], 'x\u2028y\u0085z');
  });

  test('a landing happens once per job', () {
    final d = create();
    expect(store.landed(d, 'j1'), isFalse);
    store.save(d, {'text': 'a'}, job: 'j1');
    expect(store.landed(d, 'j1'), isTrue);
    expect(store.landed(d, 'j2'), isFalse);
    final version = meta(d)['version'];
    final again = store.save(d, {'text': 'b'}, job: 'j1');
    expect(again['text'], 'a');
    expect(meta(d)['version'], version);
    // No change in the text: the landing is still written.
    store.save(d, {'text': 'a'}, job: 'j2');
    expect(store.landed(d, 'j2'), isTrue);
  });

  test('the newest landings are kept', () {
    final d = create();
    for (var n = 0; n < 60; n++) {
      store.save(d, {'text': '$n'}, job: 'j$n');
    }
    expect(store.landed(d, 'j0'), isFalse);
    expect(store.landed(d, 'j59'), isTrue);
  });

  test('store writes bump the feed', () {
    final ids = <String>[];
    store.feed.changes.listen(ids.add);
    final d = create();
    store
      ..save(d, {'text': 'x'})
      ..updateMeta(d, {'gmailDraftId': 'g1'})
      ..addAsk(d, {'q': '?'})
      ..delete(d);
    expect(ids, List.filled(5, d));
  });

  test('ranges and JSON values are compared by value', () {
    expect(
      sameJson(
        {
          'a': [1],
        },
        {
          'a': [1],
        },
      ),
      isTrue,
    );
    expect(sameJson({'a': 1}, {'b': 1}), isFalse);
    expect(sameJson([1], [1, 2]), isFalse);
    expect(sameJson(1, '1'), isFalse);
  });
}
