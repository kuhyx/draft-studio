import 'dart:convert';

import 'package:draft_studio/web.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const state = {
  'meta': {
    'id': 'a',
    'version': 2,
    'to': '',
    'subject': '',
    'lang': '',
    'phase': 'written',
    'brief': '',
    'intake': <Object?>[],
    'asks': <Object?>[],
  },
  'text': 'now',
  'claude': <Object?>[],
  'approved': false,
  'proposals': <Object?>[],
};

void main() {
  final calls = <String>[];
  DraftApi api(Object? body, {int code = 200, Map<String, String>? headers}) =>
      DraftApi(
        MockClient((request) async {
          calls.add('${request.method} ${request.url.path} ${request.body}');
          return http.Response(jsonEncode(body), code, headers: headers ?? {});
        }),
      );
  setUp(calls.clear);

  test('get and restore answer the state', () async {
    expect((await api(state).get('a')).body.text, 'now');
    expect((await api(state).restore('a', 1)).version, 2);
    expect(calls, ['GET /api/drafts/a ', 'POST /api/drafts/a/restore {"v":1}']);
  });

  test('history keeps the questions; versions only the texts', () async {
    final rows = {
      'versions': [
        {'v': 1, 'ts': 1, 'type': 'edit', 'text': 'one', 'claude': <Object>[]},
        {'ts': 2, 'type': 'ask', 'question': 'why', 'answer': 'so'},
        {
          'v': 2,
          'ts': 3,
          'type': 'restore',
          'text': 'two',
          'claude': [
            [0, 3],
          ],
        },
        {'v': 3, 'ts': 4, 'type': 'edit', 'text': 'x'},
        {'ts': 'no'},
      ],
    };
    final all = await api(rows).history('a');
    expect(all.map((row) => row.number), [1, null, 2, 3]);
    expect(all[1].body, isNull);
    expect((all[1].question, all[1].answer, all[1].type), ('why', 'so', 'ask'));
    expect(all[2].body!.claude, [(0, 3)]);
    expect(all[3].body!.claude, isEmpty);
    expect(all[0].at, DateTime.fromMillisecondsSinceEpoch(1000));
    expect((await api(rows).versions('a')).map((v) => v.number), [1, 2]);
    await expectLater(api({}).history('a'), throwsA(isA<DraftApiException>()));
  });

  test('export names the file', () async {
    final file = await api(
      'pdf',
      headers: {
        'content-disposition':
            'attachment; filename="Zolw.pdf"; '
            "filename*=UTF-8''%C5%BB%C3%B3%C5%82w.pdf",
      },
    ).export('a');
    expect(file.name, 'Żółw.pdf');
    expect(utf8.decode(file.bytes), '"pdf"');
    expect((await api('').export('a')).name, 'draft.pdf');
    await expectLater(
      api({'error': 'not-approved'}, code: 409).export('a'),
      throwsA(isA<DraftApiException>()),
    );
    expect(exportName('filename="a.pdf"'), 'a.pdf');
    expect(exportName("filename=\"c.pdf\"; filename*=UTF-8''%FF"), 'c.pdf');
    expect(exportName("filename=\"b.pdf\"; filename*=UTF-8''%E0%A"), 'b.pdf');
  });
}
