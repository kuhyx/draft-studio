// Claude's screenshot requests: parsing, the URL allowlist, alt text, marker
// swapping.
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/shotaim.dart';
import 'package:draft_studio_server/src/shotreq.dart';
import 'package:test/test.dart';

const _raw = <String, Object?>{
  'key': 'panel-1',
  'url': 'https://panel.example/',
  'steps': [
    {'kind': 'click', 'text': ' Twoje usługi '},
    {'kind': 'wait', 'text': 'Lista'},
  ],
  'highlight': 'DNS',
  'alt': 'Panel [x](y)\nnext',
};

Map<String, Object?> _aim([
  String text = '',
  String role = '',
  String within = '',
  int nth = 0,
]) => {'text': text, 'role': role, 'within': within, 'nth': nth};

void main() {
  test('only a click keeps a role and where it lands', () {
    final shot = parseShot(<String, Object?>{
      'url': 'https://panel.example/',
      'steps': [
        <String, Object?>{
          'kind': 'goto',
          'text': 'https://panel.example/dns',
          'role': 'button',
          'lands': 'nowhere',
        },
      ],
      'highlight': 'DNS',
      'alt': 'a',
    }, key: 'a');
    expect('${shot.toJson()['steps']}', isNot(contains('nowhere')));
  });

  test('a step needs an aim, and a click lands on a page or nowhere', () {
    for (final step in <Json>[
      {'kind': 'click', 'text': '', 'role': ''},
      {'kind': 'click', 'text': 'Zapisz', 'lands': 'nowhere'},
    ]) {
      expect(
        () => parseStep(step),
        throwsA(isA<ShotError>().having((e) => e.code, 'code', 'bad-spec')),
      );
    }
  });

  test('parse a shot and its two shapes', () {
    final shot = parseShot(_raw);
    expect(shot.steps.map((s) => (s.kind, s.aim.text, s.lands)), [
      ('click', 'Twoje usługi', ''),
      ('wait', 'Lista', ''),
    ]);
    expect(shot.alt, 'Panel x y next');
    expect(shot.spec(), {
      'url': 'https://panel.example/',
      'name': 'panel-1',
      'steps': [
        {'click': 'Twoje usługi'},
        {'wait': 'Lista'},
      ],
      'highlight': 'DNS',
    });
    expect(parseShot(shot.toJson()), shot);
    expect(parseShot(shot.toJson()).hashCode, shot.hashCode);
    expect('$shot', startsWith('Shot('));
    expect(parseShot({..._raw, 'highlight': ''}).spec()['highlight'], isNull);
    // A fix keeps the key.
    expect(
      parseShot({..._raw, 'key': 'Bad Key'}, key: 'panel-1').key,
      'panel-1',
    );
    expect(shot.copyWith(walk: 'w').walk, 'w');
    expect(shot.copyWith().walk, '');
  });

  final bad = <Object?>[
    'nope',
    {..._raw, 'key': 'Bad Key'},
    {..._raw, 'key': 5},
    {..._raw, 'steps': 'x'},
    {
      ..._raw,
      'steps': ['x'],
    },
    {
      ..._raw,
      'steps': [
        {'kind': 'type', 'text': 'a'},
      ],
    },
    {..._raw, 'url': null},
    {..._raw, 'fresh': 'yes'},
    {..._raw, 'highlight': 5},
    {
      ..._raw,
      'highlight': {'role': 'link'},
    },
    {
      ..._raw,
      'highlight': {'text': 'a', 'nth': true},
    },
    {
      ..._raw,
      'highlight': {'text': 'a', 'nth': '1'},
    },
    {
      ..._raw,
      'steps': [
        {'kind': 'click', 'text': '', 'role': ''},
      ],
    },
  ];
  for (final (i, raw) in bad.indexed) {
    test('bad shot $i', () {
      expect(
        () => parseShot(raw),
        throwsA(isA<ShotError>().having((e) => e.code, 'code', 'bad-spec')),
      );
    });
  }

  test('parse_shots drops bad and repeated keys', () {
    final other = {..._raw, 'key': 'other'};
    final (shots, dropped) = parseShots([
      _raw,
      {..._raw, 'key': 'x y'},
      'junk',
      other,
      {...other, 'alt': 'again'},
    ]);
    expect(shots.keys, ['panel-1']);
    expect(dropped, ['x y', '?', 'other']);
  });

  test('URLs must be written by kuhy', () {
    const kuhy =
        'Otworzyć https://panel.cyberfolks.pl/. Potem '
        '„https://x.example/a?b=1”, oraz (http://y.example).';
    expect(urlsIn(kuhy), {
      'https://panel.cyberfolks.pl',
      'https://x.example/a?b=1',
      'http://y.example',
    });
    expect(allowedUrl('https://panel.cyberfolks.pl', kuhy), isTrue);
    expect(allowedUrl('https://panel.cyberfolks.pl/', kuhy), isTrue);
    expect(allowedUrl('https://panel.cyberfolks.pl/invented', kuhy), isFalse);
    expect(allowedUrl('https://evil.example/', kuhy), isFalse);
  });

  test('clean alt is one short line', () {
    expect(cleanAlt('a ![b](c)\n<d> `e` *f*_g'), 'a b c d e f g');
    expect(cleanAlt('x' * 500), hasLength(200));
  });

  test('markers in order, once', () {
    final text = 'a\n${marker('b')}\nc [[[ IMG: a ]]]\n${marker('b')}';
    expect(markers(text), ['b', 'a']);
    expect(unknown(['b', 'a'], {'a': parseShot(_raw)}), ['b']);
  });

  test('substitute swaps and drops lines', () {
    final text =
        'Step 1\n\n${marker('a')}\n\nStep 2\n\n${marker('b')}\n\nStep 3';
    final (out, dropped) = substitute(text, {'a': '![A](assets/a.png)'});
    expect(out, 'Step 1\n\n![A](assets/a.png)\n\nStep 2\n\nStep 3');
    expect(dropped, ['b']);
    final (both, none) = substitute(text, {'a': 'A', 'b': 'B'});
    expect(both, 'Step 1\n\nA\n\nStep 2\n\nB\n\nStep 3');
    expect(none, isEmpty);
    expect(substitute('no markers', {}).$1, 'no markers');
  });

  test('substitute cuts inline and malformed markers', () {
    var (out, dropped) = substitute('see ${marker('a')} here', {});
    expect((out, dropped.join()), ('see  here', 'a'));
    (out, dropped) = substitute('x\n\n[[[IMG:broken\n\ny', {});
    expect((out, dropped.join()), ('x\n\ny', '?'));
    (out, dropped) = substitute('x\n\n${marker('a')} [[[img:b', {'a': 'A'});
    expect((out, dropped.join()), ('x', '?'));
  });

  test('sentinels normalise into exact aims', () {
    final steps = [
      {'kind': 'click', ..._aim('ZALOGUJ JAKO', '', 'GABINET')},
      {'kind': 'click', ..._aim('', 'button', 'kaliszpsycholog.pl', -1)},
      {'kind': 'goto', ..._aim('https://panel.example/x', 'button', '', 2)},
      {'kind': 'click', ..._aim('Odnów', 'button')},
    ];
    final shot = parseShot({
      ..._raw,
      'steps': steps,
      'highlight': _aim(),
      'walk': ' renew ',
      'fresh': true,
    });
    expect(shot.spec()['steps'], [
      {
        'click': {'text': 'ZALOGUJ JAKO', 'within': 'GABINET'},
      },
      {
        'click': {'role': 'button', 'within': 'kaliszpsycholog.pl', 'nth': -1},
      },
      {'goto': 'https://panel.example/x'},
      {'click': 'Odnów'},
    ]);
    expect(shot.spec()['highlight'], isNull);
    expect((shot.walk, shot.fresh), ('renew', true));
    expect(shot.urls(), ['https://panel.example/', 'https://panel.example/x']);
    expect(parseShot(shot.toJson()), shot);
    expect(
      parseShot({..._raw, 'highlight': _aim('Domeny', '', '', 1)})
          .spec()['highlight'],
      {'text': 'Domeny', 'nth': 1},
    );
  });

  test('a resolved marker becomes an image', () {
    expect(imageMd('A', 'a.png'), '![A](assets/a.png)');
  });
}
