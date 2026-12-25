// A walk's shot that frames an element and the click right after it on the same
// element agree; a login-page capture is a logged-out shot however Claude
// flagged it (kuhy, 2026-11-27).
import 'package:draft_studio_server/src/shotreq.dart';
import 'package:draft_studio_server/src/walks.dart';
import 'package:test/test.dart';

const _login = 'https://panel.example/security/login';
const _shares = 'https://panel.example/your-data/shares';

Map<String, Object?> _aim([
  String text = '',
  String role = '',
  String within = '',
  int nth = 0,
]) => {'text': text, 'role': role, 'within': within, 'nth': nth};

Map<String, Object?> _click(
  String text, {
  String role = '',
  String within = '',
  int nth = 0,
}) => {'kind': 'click', ..._aim(text, role, within, nth)};

Map<String, Object?> _cap(
  String key,
  List<Object?> steps,
  Map<String, Object?> highlight, {
  String url = _shares,
  bool fresh = false,
}) => {
  'key': key,
  'walk': 'renew',
  'fresh': fresh,
  'url': url,
  'steps': steps,
  'highlight': highlight,
  'alt': key,
};

final Map<String, Object?> _more = _aim('', 'button', 'kaliszpsycholog.pl', -1);
final Map<String, Object?> _moreClick = _click(
  '',
  role: 'button',
  within: 'kaliszpsycholog.pl',
  nth: -1,
);

List<Shot> _shots(List<Object?> raws) => [for (final r in raws) parseShot(r)];

List<Object?> _steps(List<Object?> raws) =>
    walkSpec(_shots(raws)).$1['steps']! as List<Object?>;

List<Object?> _clicks(List<Object?> raws) => [
  for (final s in _steps(raws).cast<Map<String, Object?>>())
    if (s.containsKey('click')) s['click'],
];

List<Object?> _pair(
  Map<String, Object?> highlight,
  List<Object?> steps, {
  bool fresh = false,
}) => [_cap('a', [], highlight, fresh: fresh), _cap('b', steps, _aim('Odnów'))];

void main() {
  test("the click after a shot takes its highlight's aim", () {
    expect(
      _clicks(_pair(_aim('Domeny', '', '', 1), [_click('Domeny', nth: 2)])),
      [
        {'text': 'Domeny', 'nth': 1},
      ],
    );
  });

  test('text is folded; leading waits and lands are kept', () {
    final raws = _pair(_aim('Domeny', '', 'Twoje usługi'), [
      {'kind': 'wait', ..._aim('Panel')},
      {..._click('  domeny '), 'lands': 'home'},
    ]);
    expect(_clicks(raws), [
      {'text': 'Domeny', 'within': 'Twoje usługi'},
    ]);
    expect((_steps(raws)[2]! as Map)['lands'], 'home');
  });

  test('role-only aims pair only inside the same scope', () {
    expect(_clicks(_pair(_more, [_moreClick..['nth'] = 0])), [
      {'role': 'button', 'within': 'kaliszpsycholog.pl', 'nth': -1},
    ]);
    expect(
      _clicks(
        _pair(_more, [_click('', role: 'button', within: 'inna-domena.pl')]),
      ),
      [
        {'role': 'button', 'within': 'inna-domena.pl'},
      ],
    );
    _moreClick['nth'] = -1;
  });

  final domain = _aim('Domeny', '', '', 1);
  final next = _click('Domeny', nth: 2);
  final alone = <String, List<Object?>>{
    'the page moved first': _pair(domain, [_click('Usługi'), next]),
    'a goto first': _pair(domain, [
      {'kind': 'goto', ..._aim('https://panel.example/x')},
      next,
    ]),
    'logged-out page': _pair(domain, [next], fresh: true),
    'nothing framed': _pair(_aim(), [next]),
    'another element': _pair(_aim('Hosting'), [next]),
  };
  for (final MapEntry(key: name, value: raws) in alone.entries) {
    test('left alone: $name', () {
      expect(_clicks(raws).last, {'text': 'Domeny', 'nth': 2});
    });
  }

  test('the fixed shot wins and the highlight follows its click', () {
    final [a, b] = align(
      _shots(_pair(_aim('Domeny', '', '', 1), [_click('Domeny', nth: 2)])),
      prefer: 'b',
    );
    expect((a.highlight.text, a.highlight.nth), ('Domeny', 2));
    expect(b.steps.first.aim.nth, 2);
  });

  test('plan stores the aligned walk', () {
    final (run, walks, dropped) = plan(
      [
        _cap('a', [], _aim('Domeny', '', 'Twoje usługi')),
        _cap('b', [_click('Domeny', nth: 2)], _aim('Odnów')),
      ],
      ['a', 'b'],
    );
    expect(dropped, isEmpty);
    expect(walks, {
      'renew': ['a', 'b'],
    });
    expect(run['b']!.steps.first.aim.within, 'Twoje usługi');
  });

  test('a stepless session capture of a login URL runs logged out', () {
    final (spec, at) = walkSpec(
      _shots([
        _cap('login', [], _aim(), url: _login),
        _cap('next', [_click('Domeny')], _aim()),
      ]),
    );
    expect(spec['url'], _shares); // the login capture is not a second start
    expect((spec['steps']! as List).first, {
      'shot': {
        'name': 'login',
        'highlight': null,
        'fresh': true,
        'url': _login,
      },
    });
    expect(at, [0, 2]);
  });

  test('a login capture that clicks stays a session capture', () {
    expect(
      () => walkSpec(
        _shots([
          _cap('login', [_click('x')], _aim(), url: _login),
          _cap('n', [], _aim()),
        ]),
      ),
      throwsA(isA<ShotError>()), // two starts: the walk is malformed
    );
  });

  test('a walk of login URL captures only starts there', () {
    final (spec, _) = walkSpec(
      _shots([
        _cap('login', [], _aim(), url: _login),
        _cap('again', [], _aim(), url: _login),
      ]),
    );
    expect(spec['url'], _login);
  });

  test('a unit is the capture, or every capture of its walk', () {
    final rec = <String, Object?>{
      'shots': {
        'a': {
          'shot': {'walk': 'w'},
        },
        'b': {
          'shot': {'walk': ''},
        },
      },
      'walks': {
        'w': ['a', 'c'],
      },
    };
    expect(unit(rec, 'a'), ['a', 'c']);
    expect(unit(rec, 'b'), ['b']);
    rec.remove('walks'); // records from before walks existed
    expect(unit(rec, 'a'), ['a']);
  });

  test('a standalone capture keeps its own spec and error', () {
    final one = parseShot(_cap('a', [], _aim())..['walk'] = '');
    expect(specOf([one]), one.spec());
    final (key, error) = locate([one], {'error': 'x'});
    expect(key, 'a');
    expect(error, {'error': 'x'});
  });

  test("a walk's error step is mapped to its own capture", () {
    final shots = _shots([
      _cap('a', [], _aim('Panel')),
      _cap('b', [_click('x'), _click('y')], _aim()),
    ]);
    expect(specOf(shots), walkSpec(shots).$1);
    // Steps: shot a, click x, click y, shot b.
    for (final (error, key, step) in <(Map<String, Object?>, String, int?)>[
      ({'step': 2}, 'b', 1),
      ({'step': 3}, 'b', null),
      ({}, 'a', null),
    ]) {
      final (found, local) = locate(shots, error);
      expect(found, key);
      expect(local, {'step': step});
    }
    expect(locate(shots, {'step': 9}).$1, 'b');
  });

  test('a walk with a bad capture is dropped whole', () {
    final (run, walks, dropped) = plan(
      [_cap('a', [], _aim()), _cap('b', [], _aim())..['url'] = 5],
      ['a', 'b', 'c'],
    );
    expect(run, isEmpty);
    expect(walks, isEmpty);
    expect(dropped.map((d) => d['reason']), [
      'bad-spec',
      'bad-spec',
      'no-request',
    ]);
  });
}
