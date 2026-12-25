/// Claude's screenshots before the answer: stored, fixed, dropped or held
/// (Python's `tests/test_shots.py`, `test_shots_more.py`,
/// `test_shots_keep.py`).
library;

import 'package:draft_studio_server/src/claude.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:test/test.dart';

import 'support/held_rig.dart';

const _step = 'Otworzyć $url i kliknąć „Pokaż szczegóły”.';

ShotPage _details() => ShotPage(['Pokaż szczegóły']);

String _marker(String key) => '[[[IMG:$key]]]';

/// A standalone capture: click [text] on the page, frame it.
Json _shot(String key, String text) {
  final aim = <String, Object?>{
    'text': text,
    'role': '',
    'within': '',
    'nth': 0,
  };
  return {
    'key': key,
    'walk': '',
    'fresh': false,
    'url': url,
    'steps': [
      <String, Object?>{'kind': 'click', ...aim},
    ],
    'highlight': aim,
    'alt': key.toUpperCase(),
  };
}

void main() {
  late Rig rig;
  setUp(() => rig = Rig(launcher: FakeLauncher(_details)));

  Future<(String, Json)> ask(
    String text, [
    String instruction = '[shot]',
  ]) async {
    final did = rig.textDraft(text);
    return (did, await rig.propose(did, null, instruction));
  }

  List<Json> logged(String did, String type) => [
    for (final e in rig.store.history(did))
      if (e['type'] == type) e,
  ];

  /// Claude's answer: [body], then each shot's marker line.
  void answers(List<(String, String)> keys) {
    rig.claude.onRewrite = () => {
      'replacement': [
        'Krok.',
        for (final (k, _) in keys) _marker(k),
      ].join('\n\n'),
      'captures': [for (final (k, t) in keys) _shot(k, t)],
    };
  }

  /// The `failed` list of the one held answer [body] is.
  List<Object?> failedOf(String did, Json body) {
    final view = body['held']! as Json;
    expect(rig.store.get(did)['proposals'], isEmpty);
    expect(view['requests'], isEmpty);
    return view['failed']! as List<Object?>;
  }

  test('a proposal arrives with a real stored image', () async {
    final (did, prop) = await ask(_step);
    final asset = assetsOf(rig.store, did).single;
    expect(prop['replacement'], '$_step\n\n![Pokaż szczegóły](assets/$asset)');
    expect([prop['stripped'], prop['dropped']], [<Object?>[], <Object?>[]]);
    expect(prop['partial'], isFalse);
    expect(rig.launcher.runs, 1);
    expect(logged(did, 'proposal').last['replacement'], prop['replacement']);
    final pending = (rig.store.get(did)['proposals']! as List).single as Json;
    expect(pending.containsKey('missing'), isFalse);
  });

  test('a wrong click text is fixed from what was seen', () async {
    rig.launcher.make = () => ShotPage(['Pokaż szczegóły', 'Zapisz']);
    final (_, prop) = await ask('Otworzyć $url i kliknąć „Pokaz szczegoly”.');
    expect(prop['replacement'], contains('](assets/'));
  });

  test('fixes are capped, then the line goes', () async {
    rig.launcher.make = () => ShotPage(['Zapisz']);
    final (did, body) = await ask('Otworzyć $url i kliknąć „Nic”.');
    expect(failedOf(did, body), [
      {'key': 'shot-1', 'reason': 'no-target'},
    ]);
    expect(rig.launcher.runs, 3); // the first try and two fixes
    expect(assetsOf(rig.store, did), isEmpty);
  });

  test('an invented url never opens the browser', () async {
    rig.claude.onRewrite = () => {
      'replacement': 'Krok.\n\n${_marker('a')}',
      'captures': [_shot('a', 'Zapisz')..['url'] = '${url}invented'],
    };
    final (did, body) = await ask(_step);
    expect(failedOf(did, body), [
      {'key': 'a', 'reason': 'url'},
    ]);
    expect(rig.launcher.runs, 0);
  });

  test('a capture that cannot be read is dropped', () async {
    rig.claude.onRewrite = () => {
      'replacement': 'Krok.\n\n${_marker('a')}',
      'captures': [_shot('a', 'Zapisz')..['url'] = 'ftp://panel.example/'],
    };
    final (did, body) = await ask(_step);
    expect((failedOf(did, body).single! as Json)['key'], 'a');
    expect(rig.launcher.runs, 0);
  });

  test('a fix claude cannot give drops the shot', () async {
    rig.claude.onFix = (_) => {'bad': 1};
    final (did, body) = await ask('Otworzyć $url i kliknąć „Nic”.');
    expect(failedOf(did, body), [
      {'key': 'shot-1', 'reason': 'no-target'},
    ]);
    expect(rig.launcher.runs, 1);
    rig.claude.onFix = (_) => throw const ClaudeError('down');
    final again = await ask('Otworzyć $url i kliknąć „Nic”.');
    expect(failedOf(again.$1, again.$2), isNotEmpty);
  });

  test('a fix that breaks is not swallowed', () async {
    rig.claude.onFix = (_) => throw const FormatException('broken');
    await expectLater(
      ask('Otworzyć $url i kliknąć „Nic”.'),
      throwsFormatException,
    );
  });

  test('a capture reply without a code drops the line', () async {
    rig.service.onCapture = () => (500, <String, Object?>{});
    final (did, body) = await ask(_step);
    expect(failedOf(did, body), [
      {'key': 'shot-1', 'reason': 'capture'},
    ]);
  });

  test('a replayed job whose answer is held gets that one', () async {
    rig = Rig(jobs: true);
    final did = rig.textDraft(save);
    final rec = <String, Object?>{
      'draftId': did,
      'kind': 'proposal',
      'job': 'j1',
      'ask': <String, Object?>{},
    };
    final held = rig.api.shots().held.create({
      ...rec,
      'ask': <String, Object?>{'text': save, 'from': 0, 'to': save.length},
      'answer': <String, Object?>{'text': save},
      'kuhy': save,
      'shots': <String, Object?>{},
      'dropped': <Object?>[],
    });
    final body = await rig.api.shots().answer(rec, const []);
    expect((body['held']! as Json)['id'], held['id']);
    expect(rig.launcher.runs, 0);
  });

  test('an answer without captures releases as before', () async {
    rig.claude.onRewrite = () => {
      'replacement': 'Nowy tekst',
      'captures': <Object?>[],
    };
    final (_, prop) = await ask('Stary tekst', 'x');
    expect(prop['replacement'], 'Nowy tekst');
    expect([prop['dropped'], prop['partial']], [<Object?>[], false]);
  });

  test('a link claude invented is stripped', () async {
    rig.claude.onRewrite = () => {
      'replacement': 'Nowy ![x](assets/nope.png) tekst',
      'captures': <Object?>[],
    };
    final (_, prop) = await ask('Stary tekst', 'x');
    expect(prop['replacement'], isNot(contains('nope.png')));
    expect(prop['stripped'], isNotEmpty);
  });

  test('a link that cannot be cut fails the answer', () async {
    rig.claude.onRewrite = () => {
      'replacement': 'Nowy ![a ![b](assets/x.png)](assets/y.png)',
      'captures': <Object?>[],
    };
    await expectLater(ask('Stary tekst', 'x'), throwsA(isA<ClaudeError>()));
  });

  const old = '![Twoje usługi](assets/krok3-old.png)';
  const guide = '$_step\n\n$old';

  test('some dropped lands partial and names the missing shot', () async {
    rig.launcher.make = () => ShotPage(['Zapisz']);
    answers([('a', 'Zapisz'), ('b', 'Nic')]);
    final (did, prop) = await ask(guide);
    expect([prop['partial'], prop['outcome']], [true, 'ok']);
    expect(prop['dropped'], [
      {'key': 'b', 'reason': 'no-target'},
    ]);
    expect(prop['replacement'], contains('![A](assets/a-'));
    final pending = (rig.store.get(did)['proposals']! as List).single as Json;
    expect(pending['missing'], ['b']);
  });

  test('the old image stays where its new shot is missing', () async {
    rig.launcher.make = () => ShotPage(['Zapisz']);
    answers([('a', 'Zapisz'), ('b', 'Nic')]);
    const oldTwo = '![Domeny](assets/krok4-old.png)';
    const two = '$_step\n\n$old\n\nKrok dwa.\n\n$oldTwo';
    final (did, prop) = await ask(two);
    final out = '${prop['replacement']}';
    expect(out, contains('![A](assets/a-'));
    expect(out, isNot(contains(old))); // its step got a new shot
    expect(out, contains(oldTwo)); // its step lost the new shot
    expect(prop['stripped'], isEmpty);
    final pending = (rig.store.get(did)['proposals']! as List).single as Json;
    expect(pending['missing'], ['b']);
  });

  test('a text-only rewrite keeps every image of the span', () async {
    rig.claude.onRewrite = () => {
      'replacement': 'Krótko.',
      'captures': <Object?>[],
    };
    final (_, prop) = await ask(guide);
    expect(prop['replacement'], 'Krótko.\n\n$old');
    expect(prop['stripped'], isEmpty);
    final (_, gone) = await ask(guide, 'usuń zrzuty ekranu');
    expect(gone['replacement'], 'Krótko.');
  });

  test('a first draft with every shot dropped is still delivered', () async {
    rig.launcher.make = () => ShotPage(['Zapisz']);
    rig.claude.onDraft = () => {
      'text': 'Witaj.\n\n${_marker('a')}',
      'subject': '',
      'captures': [_shot('a', 'Nic')],
    };
    final did = '${rig.store.create('text')['id']}';
    final step = await rig.api.brief(did, {'brief': '[noq] x'});
    expect((step['state']! as Json)['text'], 'Witaj.');
    expect(step['partial'], isTrue);
    expect(logged(did, 'dropped'), hasLength(1));
  });

  test("a first draft logs its stripped links and claude's subject", () async {
    rig.claude.onDraft = () => {
      'text': 'Witaj. ![x](assets/nope.png)',
      'subject': 'Temat',
      'captures': <Object?>[],
    };
    final did = '${rig.store.create('mail')['id']}';
    final step = await rig.api.brief(did, {'brief': '[noq] x'});
    final meta = (step['state']! as Json)['meta']! as Json;
    expect([meta['subject'], meta['subjectAuthor']], ['Temat', 'claude']);
    expect(logged(did, 'stripped'), hasLength(1));
  });
}
