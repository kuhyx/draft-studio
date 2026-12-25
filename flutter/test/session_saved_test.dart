import 'dart:convert';

import 'package:draft_studio/web.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class Store implements CopyStore {
  final kept = <String, String>{};

  @override
  String? read(String place) => kept[place];

  @override
  Future<void> write(String place, String copy) async => kept[place] = copy;
}

/// One draft with its history.
class Server {
  String id = 'a';
  String text = 'one';
  String to = '';
  int version = 1;
  List<Map<String, Object?>> proposals = [];
  Map<String, String> gone = {};
  List<String> holds = [];
  final history = <Map<String, Object?>>[
    {'v': 1, 'ts': 1, 'type': 'edit', 'text': 'one', 'claude': <Object>[]},
  ];
  Object? proposal = {'proposal': 1};
  final held = <Object?>[];
  final calls = <String>[];
  final fail = <String>{};
  bool offline = false;
  void Function()? during;

  Map<String, Object?> get state => {
    'meta': {
      'id': id,
      'version': version,
      'to': to,
      'subject': 'S',
      'toAuthor': 'you',
      'subjectAuthor': 'claude',
      'lang': '',
      'phase': 'written',
      'brief': '',
      'intake': <Object?>[],
      'asks': <Object?>[],
    },
    'text': text,
    'claude': <Object?>[],
    'approved': false,
    'proposals': proposals,
    'gone': gone,
    'holds': holds,
  };

  void put(String next) {
    text = next;
    history.add({
      'v': ++version,
      'ts': version,
      'type': 'edit',
      'text': next,
      'claude': <Object>[],
    });
  }

  http.Client get client => MockClient((request) async {
    final path = request.url.path.replaceFirst('/api/', '');
    calls.add(path);
    if (offline) throw http.ClientException('off');
    final step = path.split('/').last;
    during?.call();
    if (fail.contains(step)) {
      return http.Response(jsonEncode({'error': 'claude'}), 502);
    }
    final body = request.body.isEmpty
        ? const <String, Object?>{}
        : jsonDecode(request.body) as Map<String, Object?>;
    Object? answer = state;
    switch (step) {
      case 'save':
        put(body['text']! as String);
        to = body['to'] as String? ?? to;
        answer = state;
      case 'restore':
        put(history[(body['v']! as int) - 1]['text']! as String);
        answer = state;
      case 'history':
        answer = {'versions': history};
      case 'propose':
        answer = proposal;
      case 'held':
        final released = [...held];
        held.clear();
        answer = {
          'held': released.isEmpty ? <Object?>[] : released,
          'released': <Object?>[],
        };
    }
    return http.Response(jsonEncode(answer), 200);
  });
}

void main() {
  const seed = DraftSeed.listed(id: 'a', isMail: true);
  late Server server;
  late Store store;
  setUp(() {
    server = Server();
    store = Store();
  });

  DraftSession session() {
    final made = DraftSession(seed: seed, copies: store);
    addTearDown(made.dispose);
    return made;
  }

  Future<DraftSession> connected() async {
    final made = session();
    await made.connect(DraftApi(server.client));
    return made;
  }

  testWidgets('the save delay can be set', (tester) async {
    final made = DraftSession(
      seed: seed,
      copies: store,
      saveAfter: const Duration(seconds: 5),
    );
    await made.connect(DraftApi(server.client));
    made.type('one two');
    await tester.pump(const Duration(seconds: 4));
    expect(server.text, 'one');
    await tester.pump(const Duration(seconds: 1));
    expect(server.text, 'one two');
    made.dispose();
  });

  test('authors: the server says, until the owner writes', () async {
    final made = session();
    expect((made.toAuthor, made.subjectAuthor), ('you', 'you'));
    await made.connect(DraftApi(server.client));
    expect((made.toAuthor, made.subjectAuthor), ('you', 'claude'));
    server.offline = true;
    made
      ..setTo('x@y')
      ..setSubject('T');
    expect((made.toAuthor, made.subjectAuthor), ('you', 'you'));
  });

  test('dead tabs: oldest first, a changed field wins', () async {
    // Built without saving: each tab is thrown away while offline.
    final first = await deadTabOffline(server, seed, 'zero one', to: 'x@y');
    final second = await deadTabOffline(server, seed, 'one two');
    final made = await connected();
    await made.absorb([first, 'broken', '{}', second]);
    expect(made.body.text, 'zero one two');
    expect(made.to, 'x@y');
    expect(store.kept[seed.place], contains('zero one two'));
  });

  test('a save that landed is the base', () async {
    final kept = await deadTabOffline(
      server,
      seed,
      'one more',
      sent: ['one m'],
    );
    server.put('one m');
    final made = await connected();
    await made.absorb([kept]);
    expect(made.body.text, 'one more');
    expect(server.calls, isNot(contains('drafts/a/history')));
  });

  test('a landed save is found in the history', () async {
    final kept = await deadTabOffline(
      server,
      seed,
      'one more',
      sent: ['one m'],
    );
    server
      ..put('one m')
      ..put('A one m');
    final made = await connected();
    await made.absorb([kept]);
    expect(made.body.text, 'A one more');
  });

  test('without history the saved text is the base', () async {
    final kept = await deadTabOffline(server, seed, 'one!', sent: ['never']);
    server.put('A one');
    final made = await connected();
    server.fail.add('history');
    await made.absorb([kept]);
    expect(made.body.text, 'A one!');
  });

  test('offline, the page opens on the newest copy', () async {
    final kept = await deadTabOffline(server, seed, 'one two');
    server.offline = true;
    final made = await connected();
    await made.absorb([kept]);
    expect(made.body.text, 'one two');
    expect(made.status, DraftStatus.offline);
  });

  test('a copy of a trashed draft is left out', () async {
    server.id = 'b';
    final kept = await deadTabOffline(server, seed, 'old');
    server.id = 'a';
    final made = await connected();
    await made.absorb([kept]);
    expect(made.body.text, 'one');
  });

  test('a newer copy moves the server state on', () async {
    final made = await connected();
    server.put('one!');
    final kept = await deadTabOffline(server, seed, 'one!?');
    server.offline = true;
    await made.absorb([kept]);
    expect(made.body.text, 'one!?');
  });

  test('a restored version can be undone', () async {
    final made = await connected();
    made.type('one two');
    await made.sync();
    expect(await made.restoreVersion(1), isNull);
    expect(made.body.text, 'one');
    made.undo();
    expect(made.body.text, 'one two');
    made.undo();
    expect(made.body.text, 'one');
  });

  test('undo goes on into saved versions', () async {
    server
      ..put('two')
      ..put('three')
      ..put('three');
    final made = await connected();
    expect(made.canUndo, isFalse);
    expect(await made.undoSaved(), isNull);
    expect(made.body.text, 'two');
    expect(await made.undoSaved(), isNull);
    expect(made.body.text, 'one');
    expect(await made.undoSaved(), isNull);
    expect(made.body.text, 'one');
    expect(made.canUndo, isFalse);
    made
      ..redo()
      ..redo();
    expect(made.body.text, 'three');
  });

  testWidgets('a failed request marks its words, until it fades', (
    tester,
  ) async {
    final made = await connected();
    server.fail.addAll(['propose', 'ask']);
    await made.rewrite('shorter', selection: (0, 2));
    await made.ask('why', selection: (1, 3));
    expect(made.signals.value.map((s) => (s.kind, s.start, s.end)), [
      (SignalKind.failed, 0, 2),
      (SignalKind.failed, 1, 3),
    ]);
    made.type('x one');
    expect(made.signals.value.first.start, 2);
    await tester.pump(Signals.failedShown);
    expect(made.signals.value, isEmpty);
  });

  testWidgets('an edit inside the words keeps a failure quiet', (tester) async {
    final made = await connected();
    server
      ..fail.add('ask')
      ..during = () {
        if (server.calls.last.endsWith('ask')) made.type('oXe');
      };
    await made.ask('why');
    expect(made.signals.value, isEmpty);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('an answer that did not land marks its words', (tester) async {
    final made = await connected();
    server.proposal = {'outcome': 'overlap'};
    await made.rewrite('shorter');
    expect(made.signals.value.single.kind, SignalKind.overlap);
    await tester.pump(Signals.shown);
    expect(made.signals.value, isEmpty);
  });

  testWidgets('a proposal dropped as stale marks its place', (tester) async {
    server.proposals = [
      {'id': 1, 'rev': 1, 'from': 0, 'to': 3, 'replacement': 'uno'},
    ];
    final made = await connected();
    server
      ..proposals = []
      ..gone = {'1': 'stale'}
      ..put('a one');
    await made.sync();
    final mark = made.signals.value.single;
    expect((mark.kind, mark.start, mark.end), (SignalKind.gone, 2, 5));
    await tester.pump(Signals.shown);
  });

  testWidgets('a released answer marks where it was to go', (tester) async {
    var looks = 0;
    final api = DraftApi(
      MockClient((request) async {
        if (!request.url.path.endsWith('held')) {
          return request.method == 'GET'
              ? server.client.get(request.url)
              : server.client.post(request.url, body: request.body);
        }
        if (request.method == 'POST') return http.Response('{}', 200);
        looks++;
        return http.Response(
          jsonEncode({
            'held': [
              if (looks == 1)
                {
                  'id': 'h',
                  'from': 0,
                  'to': 3,
                  'requests': <Object>[],
                  'login': <Object>[],
                  'busy': false,
                  'tries': 0,
                  'failed': <Object>[],
                },
            ],
            'released': [
              if (looks == 2) {'id': 'h', 'outcome': 'gone'},
            ],
          }),
          200,
        );
      }),
    );
    server.holds = ['h'];
    final made = session();
    await made.connect(api);
    await made.held.look(api, 'a');
    expect(made.signals.value.single.kind, SignalKind.gone);
    await tester.pump(Signals.shown);
  });

  test('dead tabs: subject and brought-back proposals', () async {
    final base = await deadTabOffline(server, seed, 'one two');
    final kept = jsonEncode({
      ...jsonDecode(base) as Map<String, Object?>,
      'subject': 'New',
      'revive': [
        {'id': 7, 'rev': 1, 'from': 0, 'to': 3, 'replacement': 'uno'},
      ],
    });
    server.offline = true;
    final made = await connected();
    expect(made.server, isNull);
    await made.absorb([kept, kept]);
    expect(made.subject, 'New');
    expect(made.proposals.map((p) => p.id), [7]);
    expect(made.isDirty, isTrue);
    expect(made.server!.version, 1);
  });

  test('propose answers the outcome alone', () async {
    expect(
      await DraftApi(server.client).propose('a', const {}),
      Outcome.proposed,
    );
  });

  test('what each answer should show', () {
    expect(signalOf({'held': 1}), isNull);
    expect(signalOf({'outcome': 'stale'}), isNull);
    expect(signalOf({'outcome': 'gone'}), SignalKind.gone);
    expect(signalOf({'partial': true}), SignalKind.stripped);
    expect(
      signalOf({
        'dropped': ['x'],
      }),
      SignalKind.stripped,
    );
    expect(signalOf({'proposal': 1}), isNull);
  });

  test('a list row has its language and first words', () {
    final row = {
      'id': 'a',
      'kind': 'mail',
      'subject': '',
      'brief': '',
      'updated': 1,
    };
    final bare = DraftItem.fromJson(row);
    expect((bare.lang, bare.preview), ('', ''));
    final full = DraftItem.fromJson({...row, 'lang': 'pl', 'preview': 'Hej'});
    expect((full.lang, full.preview), ('pl', 'Hej'));
  });
}

/// The copy of a tab that saw [server], then lost it and typed [text].
Future<String> deadTabOffline(
  Server server,
  DraftSeed seed,
  String text, {
  String? to,
  List<String>? sent,
}) async {
  final other = Store();
  final tab = DraftSession(
    seed: seed,
    copies: other,
    saveAfter: const Duration(days: 1),
  );
  await tab.connect(DraftApi(server.client));
  tab.type(text);
  if (to != null) tab.setTo(to);
  final kept = jsonDecode(other.kept[seed.place]!) as Map<String, Object?>;
  // Nothing of it reaches the server any more.
  server.offline = true;
  tab.dispose();
  await Future<void>.delayed(Duration.zero);
  server.offline = false;
  return jsonEncode({...kept, 'sent': ?sent});
}
