import 'dart:convert';

import 'package:draft_studio/src/draft_api.dart';
import 'package:draft_studio/src/models.dart';
import 'package:draft_studio/src/notice.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/fake_server.dart';

const seed = DraftSeed(
  key: 'app/mail',
  text: 'Dzień dobry',
  to: 'a@b.pl',
  subject: 'Pytanie',
  lang: 'pl',
  brief: 'Ask him',
);

void main() {
  test('opens a draft with all that the app knows about it', () async {
    late http.Request seen;
    final server = FakeServer();
    final api = DraftApi(
      MockClient((request) async {
        seen = request;
        return http.Response.fromStream(
          await server.client.send(
            http.Request('POST', request.url)..body = request.body,
          ),
        );
      }),
    );
    final state = await api.open(seed);
    expect(seen.url, Uri.parse('http://127.0.0.1:8794/api/open'));
    expect(seen.headers['content-type'], startsWith('application/json'));
    expect(jsonDecode(seen.body), {
      'key': 'app/mail',
      'kind': 'mail',
      'to': 'a@b.pl',
      'subject': 'Pytanie',
      'lang': 'pl',
      'brief': 'Ask him',
      'text': 'Dzień dobry',
    });
    expect(state.id, 'd1');
    expect(state.body.text, 'Dzień dobry');
    expect(state.body.claude, [(0, 11)]);
    expect(
      const DraftSeed(key: 'a/b', text: '', isMail: false).toJson()['kind'],
      'text',
    );
  });

  test('reads questions, changes and lost screenshots', () {
    final server = FakeServer()
      ..write('Hello')
      ..asks = [
        {'span': 'Hello', 'question': 'Why?', 'answer': 'So.'},
        {'odd': true},
      ]
      ..proposals = [
        {
          'id': 3,
          'rev': 2,
          'from': 0,
          'to': 5,
          'replacement': 'Hi',
          'missing': ['login'],
        },
        {'id': 4, 'rev': 1, 'from': 5, 'to': 5, 'replacement': '!'},
        {'odd': true},
      ];
    final state = DraftState.fromJson(server.state);
    expect(state.asks.single.question, 'Why?');
    expect(state.asks.single.answer, 'So.');
    expect(state.asks.single.span, 'Hello');
    expect(state.proposals.first.missing, ['login']);
    expect(state.proposals.last.missing, isEmpty);
    expect(state.proposals.first.toJson(), {
      'id': 3,
      'rev': 2,
      'from': 0,
      'to': 5,
      'replacement': 'Hi',
      'missing': ['login'],
    });
  });

  test('tells the refusals of the server apart', () async {
    Future<Object?> failure(http.Response response) async {
      final server = FakeServer()..before = (_, _) => response;
      try {
        await server.api.save('d1', const {});
      } on DraftApiException catch (error) {
        return error;
      }
      return null;
    }

    final stale = await failure(
      reply({'error': 'stale', 'state': (FakeServer()..write('x')).state}, 409),
    );
    expect((stale! as StaleDraft).state.body.text, 'x');
    expect(
      '${await failure(reply({'error': 'not-found'}, 404))}',
      'DraftApiException(not-found)',
    );
    for (final odd in [
      reply({'x': 1}, 500),
      reply({'x': 1}),
      http.Response('<html>', 200),
    ]) {
      expect('${await failure(odd)}', 'DraftApiException(bad-response)');
    }
  });

  test('lists the versions', () async {
    final server = FakeServer()
      ..write('a')
      ..write('b');
    final all = await server.api.versions('d1');
    expect(all.map((v) => (v.number, v.body.text)), [(0, 'a'), (1, 'b')]);
    expect(all.last.at.difference(all.first.at), const Duration(minutes: 1));
    server.before = (_, _) => reply({'x': 1});
    await expectLater(
      server.api.versions('d1'),
      throwsA(isA<DraftApiException>()),
    );
  });

  test('has words for every refusal', () {
    expect(
      {
        for (final code in [
          'claude',
          'gmail',
          'not-approved',
          'no-recipient',
          'missing-asset',
          'stale',
          'server',
        ])
          DraftNotice.fromCode(code),
      },
      {
        DraftNotice.claude,
        DraftNotice.gmail,
        DraftNotice.notApproved,
        DraftNotice.noRecipient,
        DraftNotice.missingAsset,
        DraftNotice.stale,
        DraftNotice.failed,
      },
    );
  });
}
