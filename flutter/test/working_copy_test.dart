import 'dart:convert';

import 'package:draft_studio/src/edits.dart';
import 'package:draft_studio/src/models.dart';
import 'package:draft_studio/src/working_copy.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_server.dart';

final start = DateTime(2026);
DateTime at(int seconds) => start.add(Duration(seconds: seconds));

const seed = DraftSeed(key: 'a/b', text: 'one two three', to: 'x@y.z');

/// A copy and its server, both with 'one two three' and these changes.
(WorkingCopy, FakeServer) pair([List<(int, int, String)> changes = const []]) {
  final server = FakeServer()
    ..to = seed.to
    ..write(seed.text, claude: [(0, 13)]);
  for (final (from, to, words) in changes) {
    server.propose(from, to, words);
  }
  return (WorkingCopy(seed)..adopt(DraftState.fromJson(server.state)), server);
}

Future<void> save(WorkingCopy copy, FakeServer server) async {
  final patch = copy.patch();
  copy.landed(
    patch,
    await server.api.save('d1', jsonDecode(jsonEncode(patch)) as Json),
  );
}

List<String> words(WorkingCopy copy) => [
  for (final p in copy.shown)
    '${copy.body.text.substring(p.from, p.to)}>${p.replacement}',
];

void main() {
  test('starts with the words of the app, all in the tint of Claude', () {
    final copy = WorkingCopy(seed);
    expect(copy.body.text, 'one two three');
    expect(copy.body.claude, [(0, 13)]);
    expect(copy.to, 'x@y.z');
    expect(copy.isDirty, isTrue);
    expect(copy.isApproved, isFalse);
    expect(copy.canUndo, isFalse);
    expect((copy..undo()).body.text, 'one two three');
  });

  test('what the owner types is his; a pause starts a new step', () {
    final (copy, _) = pair();
    expect(copy.isDirty, isFalse);
    copy
      ..type('one two three', at(0))
      ..type('one, two three', at(0))
      ..type('one, two three!', at(0))
      ..type('one, two three!?', at(5));
    expect(copy.body.claude, [(0, 3), (4, 14)]);
    expect(copy.isDirty, isTrue);
    copy.undo();
    expect(copy.body.text, 'one, two three!');
    copy.undo();
    expect(copy.body.text, 'one two three');
    expect(copy.isDirty, isFalse);
    expect(copy.canUndo, isFalse);
    copy
      ..redo()
      ..redo();
    expect(copy.body.text, 'one, two three!?');
    expect(copy.canRedo, isFalse);
    copy
      ..undo()
      ..type('new', at(6));
    expect(copy.canRedo, isFalse);
  });

  test('keeps a limited number of steps', () {
    final (copy, _) = pair();
    for (var i = 0; i < WorkingCopy.maxSteps + 5; i++) {
      copy.type('$i', at(i * 2));
    }
    while (copy.canUndo) {
      copy.undo();
    }
    expect(copy.body.text, '4');
  });

  group('a change of Claude', () {
    test('comes in whole; the kept words stay whose they were', () async {
      final (copy, server) = pair([(0, 7, 'one and two'), (8, 13, 'four')]);
      copy.type('ONE two three', at(0));
      expect(words(copy), ['three>four']);
      copy
        ..undo()
        ..accept(copy.shown.first);
      expect(copy.body.text, 'one and two three');
      expect(copy.body.claude, [(0, 17)]);
      expect(words(copy), ['three>four']);
      await save(copy, server);
      expect(server.text, 'one and two three');
      expect(copy.isDirty, isFalse);
      expect(words(copy), ['three>four']);
    });

    test('comes in without the words he leaves out', () {
      final (copy, _) = pair([(0, 13, 'ONE two THREE')]);
      final change = copy.shown.single;
      expect(copy.hunksOf(change), const [
        Splice(0, 3, 'ONE'),
        Splice(8, 13, 'THREE'),
      ]);
      copy.accept(change, leftOut: {0});
      expect(copy.body.text, 'one two THREE');
      expect(copy.shown, isEmpty);
    });

    test('leaves its neighbours alone, also those it touches', () async {
      final (copy, server) = pair([
        (0, 3, 'eins'),
        (3, 7, ' zwei'),
        (7, 13, ' drei'),
      ]);
      copy.accept(copy.shown[1]);
      expect(words(copy), ['one>eins', ' three> drei']);
      await save(copy, server);
      expect(words(copy), ['one>eins', ' three> drei']);
      copy.accept(copy.shown.last);
      expect(copy.body.text, 'one zwei drei');
      expect(words(copy), ['one>eins']);
      await save(copy, server);
      expect(words(copy), ['one>eins']);
      expect(server.proposals, hasLength(1));
    });

    test('goes, and comes back with undo, also after a save', () async {
      final (copy, server) = pair([(0, 3, 'eins'), (8, 13, 'drei')]);
      copy.reject(copy.shown.first);
      expect(copy.body.text, 'one two three');
      expect(words(copy), ['three>drei']);
      await save(copy, server);
      expect(server.proposals, hasLength(1));
      copy.undo();
      expect(words(copy), ['one>eins', 'three>drei']);
      expect(copy.isDirty, isTrue);
      await save(copy, server);
      expect(server.proposals, hasLength(2));
      copy.redo();
      expect(words(copy), ['three>drei']);
      await save(copy, server);
      expect(server.proposals, hasLength(1));
    });

    test('that came later survives an undo of older steps', () {
      final (copy, server) = pair([(8, 13, 'drei')]);
      copy.reject(copy.shown.single);
      server.propose(0, 3, 'eins');
      copy
        ..adopt(DraftState.fromJson(server.state))
        ..undo();
      expect(words(copy), ['one>eins', 'three>drei']);
    });

    test('that Claude revised is not replaced by its old words', () {
      final (copy, server) = pair([(8, 13, 'drei')]);
      copy.type('one! two three', at(0));
      server.proposals.clear();
      server.propose(8, 13, 'trzy', id: 1, rev: 2);
      copy
        ..adopt(DraftState.fromJson(server.state))
        ..undo();
      expect(words(copy), ['three>trzy']);
    });
  });

  group('another device', () {
    test('wins where the owner did nothing', () {
      final (copy, server) = pair();
      server
        ..to = 'new@y.z'
        ..subject = 'New'
        ..write('one two three four');
      copy.adopt(DraftState.fromJson(server.state));
      expect(copy.body.text, 'one two three four');
      expect(copy.to, 'new@y.z');
      expect(copy.subject, 'New');
      expect(copy.isDirty, isFalse);
    });

    test('and the owner both keep their words, also after undo', () {
      final (copy, server) = pair([(0, 3, 'eins')]);
      copy
        ..to = 'mine@y.z'
        ..subject = 'Mine'
        ..reject(copy.shown.single)
        ..type('one two three!', at(0));
      server
        ..to = 'new@y.z'
        ..write('one two (2) three');
      copy.adopt(DraftState.fromJson(server.state));
      expect(copy.body.text, 'one two (2) three!');
      expect(copy.to, 'mine@y.z');
      expect(copy.subject, 'Mine');
      copy.undo();
      expect(copy.body.text, 'one two (2) three');
      copy.undo();
      expect(copy.body.text, 'one two (2) three');
      expect(words(copy), ['one>eins']);
    });

    test('takes a change back that an undo had brought', () async {
      final (copy, server) = pair([(8, 13, 'drei')]);
      copy.reject(copy.shown.single);
      await save(copy, server);
      copy.undo();
      server.write('one two 3');
      copy.adopt(DraftState.fromJson(server.state));
      expect(copy.shown, isEmpty);
    });
  });

  test('goes on after a restart of the app', () {
    final (copy, _) = pair([(0, 3, 'eins'), (8, 13, 'drei')]);
    copy
      ..reject(copy.shown.first)
      ..type('one two three!', at(0))
      ..subject = 'Mine'
      ..sent.add('x');
    final json = jsonDecode(jsonEncode(copy)) as Json;
    final again = WorkingCopy.fromJson(seed, json);
    expect(again.body.text, copy.body.text);
    expect(again.body.claude, copy.body.claude);
    expect(again.subject, 'Mine');
    expect(again.sent, ['x']);
    expect(words(again), words(copy));
    expect(again.canUndo, isFalse);
    expect(
      WorkingCopy.fromJson(seed, {...json, 'server': null}).server,
      isNull,
    );
    expect(() => WorkingCopy.fromJson(seed, const {}), throwsFormatException);
  });

  test('an older text comes back as one step', () {
    final copy = WorkingCopy(const DraftSeed(key: 'a/b', text: 'new'))
      ..restore(const Tinted('old', [(0, 1)]));
    expect(copy.body.text, 'old');
    expect(copy.body.claude, [(0, 1)]);
    copy.undo();
    expect(copy.body.text, 'new');
    copy.restore(const Tinted('new', []));
    expect((copy.canUndo, copy.canRedo), (false, true));
  });

  test('a copy from before the language was kept still opens', () {
    const seed = DraftSeed(key: 'a/b', text: 'x', lang: 'pl');
    final json = jsonDecode(
      jsonEncode(WorkingCopy(seed)..type('xy', DateTime(2026))),
    );
    final copy = WorkingCopy.fromJson(seed, (json as Json)..remove('lang'));
    expect((copy.body.text, copy.lang), ('xy', 'pl'));
  });

  test('a fresh draft after the trash knows no old steps', () {
    final server = FakeServer()..write('one');
    server.propose(0, 3, 'two');
    final copy = WorkingCopy(const DraftSeed(key: 'a/b', text: 'one'))
      ..adopt(DraftState.fromJson(server.state));
    copy.reject(copy.shown.single);
    final fresh = FakeServer()..write('one');
    fresh.propose(0, 3, 'three');
    final json = fresh.state;
    (json['meta']! as Json)['id'] = 'd2';
    copy.adopt(DraftState.fromJson(json));
    expect(copy.shown.single.replacement, 'three');
    expect((copy.canUndo, copy.isDirty), (false, false));
  });
}
