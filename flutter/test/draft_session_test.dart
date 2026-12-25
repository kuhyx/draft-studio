import 'dart:async';
import 'dart:math';

import 'package:draft_studio/src/draft_session.dart';
import 'package:draft_studio/src/models.dart';
import 'package:draft_studio/src/notice.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_server.dart';

const seed = DraftSeed(key: 'a/b', text: 'one two three', to: 'x@y.z');
const pause = Duration(seconds: 1);

late SharedPreferences prefs;

DraftSession open([FakeServer? server]) {
  final session = DraftSession(seed: seed, prefs: prefs);
  if (server != null) unawaited(session.connect(server.api));
  return session;
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  testWidgets('works without a server and goes on later', (tester) async {
    final server = FakeServer();
    final session = open();
    expect(session.status, DraftStatus.local);
    expect(session.asks, isEmpty);
    session
      ..type('one two three!')
      ..setTo('new@y.z')
      ..setSubject('New');
    await tester.pump(pause);
    await session.sync();
    expect(session.status, DraftStatus.local);
    expect(await session.ask('Why?'), DraftNotice.offline);
    session.dispose();

    final again = open(server);
    expect(again.body.text, 'one two three!');
    final seen = <DraftStatus>{};
    again.addListener(() => seen.add(again.status));
    await tester.pump();
    expect(seen, [DraftStatus.saving, DraftStatus.saved]);
    expect(server.text, 'one two three!');
    expect((server.to, server.subject), ('new@y.z', 'New'));
    expect((again.to, again.subject), ('new@y.z', 'New'));
    again.dispose();
  });

  testWidgets('starts anew when the kept copy is broken', (tester) async {
    await prefs.setString('draft_studio.a/b', '{"server": 1}');
    final session = open();
    expect(session.body.text, 'one two three');
    session.dispose();
  });

  testWidgets('saves after a pause, not at each letter', (tester) async {
    final server = FakeServer();
    final session = open(server);
    await tester.pump();
    var told = 0;
    session
      ..addListener(() => told++)
      ..type('one two three 4');
    expect(told, 1);
    await tester.pump(const Duration(milliseconds: 500));
    session.type('one two three 45');
    await tester.pump(const Duration(milliseconds: 500));
    expect(server.saves, isEmpty);
    await tester.pump(pause);
    expect(server.saves.single['text'], 'one two three 45');
    expect(server.calls, ['open', 'drafts/d1/save']);
    session
      ..undo()
      ..redo();
    expect(session.canUndo, isTrue);
    expect(session.canRedo, isFalse);
    await tester.pump(pause);
    expect(server.saves, hasLength(1));
    session.dispose();
  });

  testWidgets('a lost answer never doubles the text', (tester) async {
    final server = FakeServer();
    final session = open(server);
    await tester.pump();
    server.after = (path) => path.endsWith('save') ? throw lost : null;
    session.type('one two three 4');
    await tester.pump(pause);
    expect(session.status, DraftStatus.offline);
    server.after = null;
    session.type('one two three 45');
    await tester.pump(pause);
    expect(server.text, 'one two three 45');
    expect(session.status, DraftStatus.saved);

    // The same, and somebody else wrote on top of it.
    server.after = (path) => path.endsWith('save') ? throw lost : null;
    session.type('one two three 456');
    await tester.pump(pause);
    server
      ..after = null
      ..write('zero one two three 456');
    session.type('one two three 4567');
    await tester.pump(pause);
    expect(session.body.text, 'zero one two three 4567');
    expect(server.text, 'zero one two three 4567');
    session.dispose();
  });

  testWidgets('a save that never left is not taken for one that did', (
    tester,
  ) async {
    final server = FakeServer();
    final session = open(server);
    await tester.pump();
    server.before = (path, _) => path.endsWith('save') ? throw off : null;
    session.type('one two three 4');
    await tester.pump(pause);
    expect(session.status, DraftStatus.offline);
    server
      ..before = null
      ..write('zero one two three');
    await session.sync();
    expect(server.text, 'zero one two three 4');
    expect(server.calls, isNot(contains('drafts/d1/history')));
    session.dispose();
  });

  testWidgets('joins what another device wrote meanwhile', (tester) async {
    final server = FakeServer();
    final session = open(server);
    await tester.pump();
    server.write('zero one two three');
    session.type('one two three four');
    await tester.pump(pause);
    expect(server.text, 'zero one two three four');
    expect(session.status, DraftStatus.saved);
    server.write('new');
    await session.sync();
    expect(session.body.text, 'new');
    session.dispose();
  });

  testWidgets('an edit goes out although the look before it failed', (
    tester,
  ) async {
    final server = FakeServer();
    final session = open(server);
    await tester.pump();
    server.before = (path, _) => path == 'open' ? throw off : null;
    // Nothing to send: it is just offline.
    await session.sync();
    expect(session.status, DraftStatus.offline);
    expect(server.saves, isEmpty);

    // Somebody wrote first: the save is refused, and joins what it hears.
    server.write('zero one two three');
    server.calls.clear();
    session.type('one two three four');
    await session.sync();
    expect(server.calls, ['open', 'drafts/d1/save', 'drafts/d1/save']);
    expect(server.text, 'zero one two three four');
    expect(session.body.text, 'zero one two three four');
    expect(session.status, DraftStatus.saved);

    // The draft is in the trash: refused, and the edit waits here.
    server.before = (path, _) =>
        path == 'open' ? throw off : reply({'error': 'not-found'}, 404);
    session.type('zero one two three four 5');
    await session.sync();
    expect(session.status, DraftStatus.refused);
    expect(session.refusal, 'not-found');
    expect(session.isDirty, isTrue);
    server.before = null;
    await session.sync();
    expect(server.text, 'zero one two three four 5');
    session.dispose();
  });

  testWidgets('a change told of during a look is looked at too', (
    tester,
  ) async {
    final server = FakeServer();
    final session = open(server);
    await tester.pump();
    server.after = (path) {
      server
        ..after = null
        ..write('new');
      unawaited(session.sync());
    };
    await session.sync();
    expect(session.body.text, 'one two three');
    await tester.pump();
    expect(session.body.text, 'new');
    session.dispose();
  });

  testWidgets('a refused save waits and tries again', (tester) async {
    final server = FakeServer();
    final session = open(server);
    await tester.pump();
    server.before = (path, _) =>
        path.endsWith('save') ? reply({'error': 'server'}, 500) : null;
    session.type('x');
    await tester.pump(pause);
    expect(session.status, DraftStatus.refused);
    server.before = null;
    await session.sync();
    expect(server.text, 'x');
    session.dispose();
  });

  testWidgets('who types on is saved at his next pause', (tester) async {
    final server = FakeServer();
    final session = open(server);
    await tester.pump();
    var letters = 0;
    server.after = (path) {
      if (path.endsWith('save') && letters < 4) {
        session.type('one two three ${++letters}');
      }
    };
    session.type('one two three 0');
    await tester.pump(const Duration(milliseconds: 800));
    expect(server.saves, hasLength(3));
    expect(session.status, DraftStatus.saving);
    await tester.pump(pause);
    await tester.pump(pause);
    expect(server.text, 'one two three 4');
    expect(session.status, DraftStatus.saved);
    session.dispose();
  });

  testWidgets('leaving the page still sends the last words', (tester) async {
    final server = FakeServer();
    final session = open(server);
    await tester.pump();
    session
      ..type('one two three 4')
      ..dispose();
    // He is back before the save arrives, and types at once.
    final again = open()..type('one two three 45');
    await tester.pump();
    expect(server.text, 'one two three 4');
    await again.connect(server.api);
    expect(server.text, 'one two three 45');
    again.dispose();
  });

  testWidgets('takes and drops the changes of Claude', (tester) async {
    final server = FakeServer()
      ..write(seed.text)
      ..propose(0, 3, 'eins')
      ..propose(8, 13, 'drei');
    final session = open(server);
    await tester.pump();
    expect(session.hunksOf(session.proposals.first), hasLength(1));
    session
      ..accept(session.proposals.first)
      ..reject(session.proposals.single);
    await tester.pump(pause);
    expect(server.text, 'eins two three');
    expect(server.proposals, isEmpty);
    session.dispose();
  });

  testWidgets('asks about the selection or the whole text', (tester) async {
    final server = FakeServer();
    final session = open(server);
    await tester.pump();
    final asked = session.ask('Why?', selection: (4, 7));
    expect(session.jobs, [DraftJob.ask]);
    expect(await asked, isNull);
    expect(session.jobs, isEmpty);
    expect(await session.ask('How?'), isNull);
    expect(
      [for (final ask in session.asks) (ask.span, ask.question, ask.answer)],
      [('two', 'Why?', 'Because.'), ('one two three', 'How?', 'Because.')],
    );
    session.dispose();
  });

  testWidgets('a rewrite takes in the changes it touches', (tester) async {
    final server = FakeServer()
      ..write(seed.text)
      ..propose(0, 3, 'eins')
      ..propose(4, 4, 'a ')
      ..propose(8, 13, 'drei')
      ..rewrite = (_) => 'uno due';
    final session = open(server);
    await tester.pump();
    final target = session.targetOf((1, 5));
    expect(target.span, (0, 5));
    expect(target.previous, 'eins a t');
    expect(target.revises, [1, 2]);
    expect(session.targetOf(null).revises, [1, 2, 3]);
    expect(await session.rewrite('Italian', selection: (1, 5)), isNull);
    expect(session.proposals.first.replacement, 'uno due');
    expect(session.proposals, hasLength(2));
    session.dispose();
  });

  testWidgets('says what became of a rewrite', (tester) async {
    final server = FakeServer()..rewrite = (_) => 'one two three';
    final session = open(server);
    await tester.pump();
    expect(await session.rewrite(''), DraftNotice.unchanged);
    for (final (answer, notice) in [
      ({'outcome': 'stale'}, DraftNotice.dropped),
      ({'held': 1}, DraftNotice.held),
    ]) {
      server.before = (path, _) =>
          path.endsWith('propose') ? reply(answer) : null;
      expect(await session.rewrite(''), notice);
    }
    for (final (error, notice) in <(Exception, DraftNotice)>[
      (lost, DraftNotice.stillWorking),
      (off, DraftNotice.offline),
      (http.ClientException('x'), DraftNotice.offline),
    ]) {
      server.before = (path, _) =>
          path.endsWith('propose') ? throw error : null;
      expect(await session.rewrite(''), notice);
    }
    session.dispose();
  });

  testWidgets('approves the text he sees, and puts it in Gmail', (
    tester,
  ) async {
    final server = FakeServer();
    final session = open(server);
    await tester.pump();
    expect(await session.toGmail(), DraftNotice.notApproved);
    session.type('final');
    expect(await session.setApproved(approved: true), isNull);
    expect(server.text, 'final');
    expect(session.isApproved, isTrue);
    expect(await session.toGmail(), DraftNotice.inGmail);
    expect(await session.setApproved(approved: false), isNull);
    expect(session.isApproved, isFalse);

    server.before = (path, _) {
      if (path.endsWith('approve')) server.write('other');
      return null;
    };
    expect(await session.setApproved(approved: true), DraftNotice.stale);
    session.dispose();
  });

  testWidgets('two devices on a bad line end with the same text', (
    tester,
  ) async {
    for (var round = 0; round < 100; round++) {
      final dice = Random(round);
      final server = FakeServer();
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      final one = open(server);
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      final two = open(server);
      await tester.pump();
      final marks = <String>[];
      server
        ..before = ((_, _) => dice.nextInt(6) == 0 ? throw off : null)
        ..after = (_) => dice.nextInt(6) == 0 ? throw lost : null;
      for (var step = 0; step < 25; step++) {
        final session = dice.nextBool() ? one : two;
        final text = session.body.text;
        final at = dice.nextInt(text.length + 1);
        final mark = String.fromCharCode(0x4E00 + step);
        marks.add(mark);
        session.type(text.replaceRange(at, at, mark));
        if (dice.nextInt(3) == 0) {
          await tester.pump(pause);
        }
        if (dice.nextInt(5) == 0) unawaited(session.sync());
      }
      server
        ..before = null
        ..after = null;
      await tester.pump(pause);
      for (var i = 0; i < 3; i++) {
        await one.sync();
        await two.sync();
      }
      expect(one.body.text, server.text, reason: 'round $round');
      expect(two.body.text, server.text, reason: 'round $round');
      for (final mark in marks) {
        expect(
          mark.allMatches(server.text),
          hasLength(1),
          reason: 'round $round: $mark in ${server.text}',
        );
      }
      one.dispose();
      two.dispose();
    }
  });
}
