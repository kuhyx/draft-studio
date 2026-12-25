import 'dart:async';
import 'dart:typed_data';

import 'package:draft_studio/src/draft_session.dart';
import 'package:draft_studio/src/models.dart';
import 'package:draft_studio/src/notice.dart';
import 'package:draft_studio/src/picture_refs.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_server.dart';

const seed = DraftSeed(key: 'a/b', text: 'one two three', to: 'x@y.z');

late SharedPreferences prefs;

/// A session on a draft where Claude proposes two changes in one stretch.
Future<(DraftSession, FakeServer)> proposed(WidgetTester tester) async {
  final server = FakeServer();
  final session = DraftSession(seed: seed, prefs: prefs);
  unawaited(session.connect(server.api));
  await tester.pump();
  server.propose(0, 13, 'uno two tres');
  await session.sync();
  return (session, server);
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  testWidgets('accepts one change and keeps the other', (tester) async {
    final (session, server) = await proposed(tester);
    final one = session.proposals.single;
    expect(session.hunksOf(one), hasLength(2));
    expect(await session.settle(one, {0}, accept: true), isNull);
    expect(session.body.text, 'uno two three');
    expect(server.text, 'uno two three');
    expect(session.proposals.single.replacement, 'uno two tres');
    session.dispose();
  });

  testWidgets('rejects one change and keeps the other', (tester) async {
    final (session, server) = await proposed(tester);
    final one = session.proposals.single;
    expect(await session.settle(one, {0}, accept: false), isNull);
    expect(session.body.text, 'one two three');
    expect(server.proposals.single['replacement'], 'one two tres');
    expect(session.proposals.single.replacement, 'one two tres');
    session.dispose();
  });

  testWidgets('needs no server for all the changes', (tester) async {
    final (session, server) = await proposed(tester);
    server.before = (path, body) => throw off;
    await session.settle(session.proposals.single, {0, 1}, accept: true);
    expect(session.body.text, 'uno two tres');
    expect(session.proposals, isEmpty);
    session.undo();
    await session.settle(session.proposals.single, {0, 1}, accept: false);
    expect(session.body.text, 'one two three');
    expect(session.proposals, isEmpty);
    session.dispose();
  });

  testWidgets('shows what is there when Claude revised it', (tester) async {
    final (session, server) = await proposed(tester);
    final one = session.proposals.single;
    server.before = (path, body) {
      if (path.endsWith('accept')) server.proposals.single['rev'] = 2;
      return null;
    };
    expect(await session.settle(one, {0}, accept: true), isNull);
    expect(session.body.text, 'one two three');
    expect(session.proposals.single.rev, 2);
    session.dispose();
  });

  testWidgets('does nothing to a proposal that is gone', (tester) async {
    final (session, server) = await proposed(tester);
    final one = session.proposals.single;
    server.proposals = [];
    await session.sync();
    server.calls.clear();
    expect(await session.settle(one, {}, accept: true), isNull);
    expect(server.calls.where((path) => path.contains('/proposals/')), isEmpty);
    expect(session.body.text, 'one two three');
    session.dispose();
  });

  testWidgets('tells what the server refused until it answers', (tester) async {
    final (session, server) = await proposed(tester);
    final one = session.proposals.single;
    server.before = (path, body) =>
        path.endsWith('reject') ? reply({'error': 'not-approved'}, 409) : null;
    expect(
      await session.settle(one, {0}, accept: false),
      DraftNotice.fromCode('not-approved'),
    );
    expect(session.refusal, 'not-approved');
    server.before = (path, body) => reply({'error': 'bad-json'}, 400);
    await session.sync();
    expect(session.status, DraftStatus.refused);
    expect(session.refusal, 'bad-json');
    server.before = null;
    await session.sync();
    expect(session.refusal, isNull);
    session.dispose();
  });

  testWidgets('drops every change in one step', (tester) async {
    final (session, server) = await proposed(tester);
    server.propose(13, 13, '!');
    await session.sync();
    expect(session.proposals, hasLength(2));
    session.rejectAll();
    expect(session.proposals, isEmpty);
    session.undo();
    expect(session.proposals, hasLength(2));
    session
      ..rejectAll()
      ..rejectAll();
    session.undo();
    expect(session.proposals, hasLength(2));
    session.dispose();
  });

  testWidgets('tells which decision the server refused', (tester) async {
    final server = FakeServer()
      ..held = [
        {
          'id': 'h1',
          'kind': 'proposal',
          'requests': [
            {'id': 'r1', 'reason': 'request', 'detail': 'Save'},
          ],
          'login': <String>[],
          'busy': false,
          'tries': 0,
          'failed': <Object?>[],
        },
      ]
      ..before = (path, _) =>
          path.endsWith('grant') ? reply({'error': 'profile-busy'}, 409) : null;
    final session = DraftSession(seed: seed, prefs: prefs);
    unawaited(session.connect(server.api));
    await tester.pumpAndSettle();
    final request = session.held.list.single.requests.single;
    expect(session.held.refusalOf(request.id), isNull);
    expect(await session.held.decide(request, [true]), DraftNotice.profileBusy);
    expect(session.held.refusalOf(request.id), 'profile-busy');
    session.dispose();
  });

  testWidgets('an old refusal does not outlive a too large picture', (
    tester,
  ) async {
    final (session, server) = await proposed(tester);
    server.before = (path, body) =>
        path.endsWith('approve') ? reply({'error': 'not-approved'}, 409) : null;
    await session.setApproved(approved: true);
    expect(session.refusal, 'not-approved');
    final big = Uint8List(maxPictureBytes + 1);
    expect(
      await session.addPicture('a.png', big, caret: () => 0),
      DraftNotice.tooLarge,
    );
    expect(session.refusal, isNull);
    session.dispose();
  });
}
