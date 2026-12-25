/// Walkthrough specs: aims, shot and goto steps, the implicit legacy shot.
library;

import 'package:draft_studio_server/src/capture/aim.dart';
import 'package:draft_studio_server/src/capture/spec.dart';
import 'package:draft_studio_server/src/errors.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:test/test.dart';

const u = 'https://panel.example/your-data/shares';
const login = 'https://panel.example/security/login';
const row = 'GABINET PSYCHOLOGICZNY ANNA LEŚNIAK-JARECKA';
const walk = <String, Object?>{
  'url': u,
  'name': 'renew',
  'steps': <Object?>[
    <String, Object?>{
      'shot': <String, Object?>{'name': 'login', 'fresh': true, 'url': login},
    },
    <String, Object?>{
      'click': <String, Object?>{'text': 'ZALOGUJ JAKO', 'within': row},
    },
    <String, Object?>{
      'shot': <String, Object?>{
        'name': 'dashboard',
        'highlight': <String, Object?>{
          'text': 'Domeny',
          'within': 'Twoje usługi',
        },
      },
    },
    <String, Object?>{
      'click': <String, Object?>{'text': 'Domeny', 'within': 'Twoje usługi'},
    },
    <String, Object?>{
      'shot': <String, Object?>{
        'name': 'domains',
        'highlight': <String, Object?>{
          'role': 'button',
          'within': 'kaliszpsycholog.pl',
          'nth': -1,
        },
      },
    },
    <String, Object?>{
      'click': <String, Object?>{
        'role': 'button',
        'within': 'kaliszpsycholog.pl',
        'nth': -1,
      },
    },
    <String, Object?>{'goto': 'https://panel.example/services/domains'},
    <String, Object?>{
      'shot': <String, Object?>{'name': 'menu', 'highlight': 'Odnów'},
    },
  ],
};

Matcher specError(String detail) =>
    throwsA(isA<SpecError>().having((e) => e.detail, 'detail', detail));

Json _walk(List<Object?> steps, [Json extra = const {}]) => {
  'url': u,
  'name': 'w',
  'steps': steps,
  ...extra,
};

Json _shot(Json shot) => {'shot': shot};

void main() {
  test('a plain text aim stays a string', () {
    final aim = parseAim('  Domeny ', 'x');
    expect(aim, const Aim(text: 'Domeny'));
    expect(aim.plain, isTrue);
    expect(aim.toJson(), 'Domeny');
    expect(aim.label(), 'Domeny');
    expect(aim.hashCode, const Aim(text: 'Domeny').hashCode);
    expect('$aim', contains('Domeny'));
  });

  test('scoped and icon aims round trip', () {
    final scoped = parseAim({
      'text': 'Domeny',
      'within': 'Twoje usługi',
      'nth': 2,
    }, 'x');
    expect(scoped.label(), 'Domeny within „Twoje usługi” #2');
    final icon = parseAim({
      'role': 'button',
      'within': 'kaliszpsycholog.pl',
      'nth': -1,
    }, 'x');
    expect(icon.label(), 'button within „kaliszpsycholog.pl” #-1');
    for (final aim in [scoped, icon]) {
      expect(aim.plain, isFalse);
      expect(parseAim(aim.toJson(), 'x'), aim);
    }
    expect(icon.js(), {
      'text': null,
      'role': 'button',
      'within': 'kaliszpsycholog.pl',
      'nth': -1,
    });
  });

  test('bad aims', () {
    for (final raw in <Object?>[
      3,
      ' ',
      <String, Object?>{},
      {'text': 'a', 'role': 'button'},
      {'role': 'link'},
      {'role': null},
      {'text': 'a', 'nth': 0},
      {'text': 'a', 'nth': true},
      {'text': 'a', 'nth': 99},
      {'text': 'a', 'within': ''},
      {'text': 'a', 'within': null},
      {'text': 'a', 'near': 'b'},
      {'text': 'x' * 201},
    ]) {
      expect(() => parseAim(raw, 'step-3'), specError('step-3'));
    }
  });

  test("strip is Python's", () {
    expect(pyStrip('\x1c\x85\u3000a b \n'), 'a b');
    expect(pyStrip('\ufeffa\u200b'), '\ufeffa\u200b');
  });

  test('a walk parses and round trips', () {
    final spec = parse(walk);
    expect(spec.walk, isTrue);
    expect(spec.highlight, isNull);
    expect(spec.steps.map((s) => s.kind), [
      'shot', 'click', 'shot', 'click', 'shot', 'click', 'goto', 'shot', //
    ]);
    final first = spec.steps[0];
    final click = spec.steps[1];
    expect(
      (first.text, first.fresh, first.url, first.aim),
      ('login', true, login, null),
    );
    expect(click.text, 'ZALOGUJ JAKO within „$row”');
    expect(click.target, const Aim(text: 'ZALOGUJ JAKO', within: row));
    expect(spec.steps.last.aim, const Aim(text: 'Odnów'));
    expect(spec.steps[6].text, 'https://panel.example/services/domains');
    final again = parse(spec.toJson());
    expect(again, spec);
    expect(again.hashCode, spec.hashCode);
    expect(again.steps.first.hashCode, first.hashCode);
    expect('$spec ${spec.steps.first}', contains('login'));
    expect(spec.plan(), spec.steps);
  });

  test('a legacy spec gets one implicit shot', () {
    final spec = parse({
      'url': u,
      'name': 'one',
      'steps': [
        {'click': 'Domeny'},
      ],
      'highlight': 'DNS',
    });
    expect(spec.walk, isFalse);
    expect(spec.steps, const [Step('click', 'Domeny')]);
    expect(spec.highlight, const Aim(text: 'DNS'));
    expect(spec.steps[0].target, const Aim(text: 'Domeny'));
    expect(spec.plan().last, const Step('shot', 'one', aim: Aim(text: 'DNS')));
    expect(spec.toJson()['highlight'], 'DNS');
    expect(parse(spec.toJson()), spec);
  });

  test('lands, type and a numbered shot', () {
    final spec = parse(
      _walk([
        {'click': 'a', 'lands': 'home'},
        {'click': 'b', 'lands': null},
        {
          'type': {'into': 'Szukaj', 'text': ' dom '},
        },
        _shot({'name': 7}),
        _shot({'name': 'f', 'fresh': true, 'url': login}),
      ]),
    );
    expect(spec.steps[0].lands, home);
    expect(spec.steps[1].lands, isNull);
    expect(spec.steps[2].text, 'Szukaj ← „dom”');
    expect(spec.steps[2].typed, 'dom');
    expect(spec.steps[3].text, '7');
    expect(spec.steps[3].framed, isEmpty);
    expect(parse(spec.toJson()), spec);
  });

  test('a walk rejects', () {
    final cases = <(Object?, String)>[
      (
        _walk(
          [
            _shot({'name': 'a'}),
          ],
          {'highlight': 'x'},
        ),
        'highlight',
      ),
      (
        _walk([
          {'shot': 'a'},
        ]),
        'step-0',
      ),
      for (final shot in <Json>[
        {'name': 'Bad'},
        <String, Object?>{},
        {'name': true},
        {'name': 'a\n'},
        {'name': 'a', 'fresh': true},
        {'name': 'a', 'fresh': null},
        {'name': 'a', 'url': 'https://x/'},
        {'name': 'a', 'fresh': true, 'url': 'ftp://x/'},
        {'name': 'a', 'fresh': true, 'url': 'https://[x/'},
        {'name': 'a', 'fresh': 1, 'url': 'https://x/'},
        {'name': 'a', 'zoom': 2},
        {
          'name': 'a',
          'highlight': {'role': 'x'},
        },
      ])
        (_walk([_shot(shot)]), 'step-0'),
      (
        _walk([
          _shot({'name': 'a'}),
          _shot({'name': 'a'}),
        ]),
        'step-1',
      ),
      (
        _walk([
          _shot({'name': 'a'}),
          {'goto': 'file:///etc/passwd'},
        ]),
        'step-1',
      ),
      for (final step in <Object?>[
        {
          'click': {'text': 'a', 'nth': 0},
        },
        {
          'wait': {'text': 'a'},
        },
        {'click': 'a', 'lands': 'away'},
        {'press': 'a'},
        {
          'type': {'into': 'a'},
        },
        {'type': 'x'},
        {'click': 'a', 'wait': 'b'},
        {'click': '  '},
        'click',
        <String, Object?>{},
      ])
        (_walk([step]), 'step-0'),
    ];
    for (final (body, detail) in cases) {
      expect(() => parse(body), specError(detail), reason: '$body');
    }
  });
  test('a grant and a denial round trip and never equal each other', () {
    const grant = Grant(2, click: true, requests: [('POST', 'http://x/a')]);
    final again = Grant.fromJson(grant.toJson());
    expect(again, grant);
    expect(again.hashCode, grant.hashCode);
    const denial = Denial(2, click: true, requests: [('POST', 'http://x/a')]);
    expect(Denial.fromJson(denial.toJson()), denial);
    expect(denial, isNot(grant));
    expect(grant, isNot(denial));
    expect('$grant $denial', startsWith('Grant('));
    expect('$denial', startsWith('Denial('));
    expect(
      () => Grant.fromJson(const {
        'step': 0,
        'click': false,
        'requests': [
          ['POST'],
        ],
      }),
      throwsA(isA<ValueError>()),
    );
  });
}
