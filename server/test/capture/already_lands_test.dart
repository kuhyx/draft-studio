/// A skipped click leaves the walk where the click would have (cyber_Folks).
///
/// Live (2026-11-27): the panel shows its side menu on every page, so in the
/// owner's view the shares page itself met the goal of "ZALOGUJ JAKO" and the
/// dashboard shot was taken there. A click step names where it `lands`.
library;

import 'package:draft_studio_server/src/capture/errors.dart' as errors;
import 'package:draft_studio_server/src/capture/runner.dart';
import 'package:draft_studio_server/src/capture/spec.dart';
import 'package:draft_studio_server/src/capture/volatile.dart';
import 'package:test/test.dart';

import '../support/capture_fakes.dart';

const _shares = 'https://panel.example/your-data/shares';
const _root = 'https://panel.example/';
const _dash = 'https://panel.example/dashboard';
const _click = {'text': 'ZALOGUJ JAKO', 'within': 'GABINET'};
const _domeny = {'text': 'Domeny', 'within': 'Twoje usługi'};
// The shares page in the owner's view: his own row, and the menu of every page.
const _menu = (
  ['menu', 'KONTO 00000000', 'Twoje usługi', 'Domeny'],
  {
    'Twoje usługi': ['Domeny'],
  },
);
const _dashboard = (
  ['Twoje usługi', 'Domeny', 'Pulpit'],
  {
    'Twoje usługi': ['Pulpit', 'Domeny'],
  },
);

Spec _walk(String lands) => parse({
  'url': _shares,
  'name': 'renew',
  'steps': [
    {'click': _click, 'lands': lands},
    {'wait': 'Twoje usługi'},
    {
      'shot': {'name': 'd', 'highlight': _domeny},
    },
  ],
});

Iterable<Object?> _verbs(FakePage page) => page.calls.map((c) => c.first);

List<List<Object?>> _gotos(FakePage page) =>
    page.calls.where((c) => c.first == 'goto').toList();

Iterable<String> _names(List<(String, Object)> shots) => shots.map((s) => s.$1);

void main() {
  test('a skipped click that lands home shoots on the root', () async {
    final page = FakePage([], pages: {_shares: _menu, _root: _dashboard});
    expect(_names(await runAll(page, _walk('home'))), ['d']);
    expect(page.where, _root);
    expect(_gotos(page), [
      ['goto', _shares],
      ['goto', _root],
    ]);
    expect(_verbs(page), isNot(contains('click')));
  });

  test('a skipped click that lands on a url opens that url', () async {
    final page = FakePage([], pages: {_shares: _menu, _dash: _dashboard});
    expect(_names(await runAll(page, _walk(_dash))), ['d']);
    expect(page.where, _dash);
    expect(page.calls, isNot(contains(equals(['goto', _root]))));
  });

  test('a run already where the click lands is not reloaded', () async {
    final page = FakePage(
      [],
      redirects: {_shares: _root},
      pages: {_root: _dashboard},
    );
    expect(_names(await runAll(page, _walk('home'))), ['d']);
    expect(_gotos(page), [
      ['goto', _shares],
    ]);
  });

  test('a goal met here but not where the click lands: no-target', () async {
    final page = FakePage(
      [],
      pages: {
        _shares: _menu,
        _root: (['Pulpit'], {}),
      },
    );
    await expectLater(
      runAll(page, _walk('home')),
      throwsA(
        isA<errors.NoTarget>().having(
          (e) => (e.extra['step'], e.extra['text']),
          'where',
          (0, 'GABINET'),
        ),
      ),
    );
  });

  test('a lands goal can be the next shot target alone', () async {
    final page = FakePage([], pages: {_shares: _menu, _root: _dashboard});
    final spec = parse({
      'url': _shares,
      'name': 'renew',
      'steps': [
        {'click': _click, 'lands': 'home'},
        {
          'shot': {'name': 'd', 'highlight': _domeny},
        },
      ],
    });
    expect(_names(await runAll(page, spec)), ['d']);
    expect(page.where, _root);
    expect(_verbs(page), isNot(contains('click')));
  });

  test('a present button is clicked and lands changes nothing', () async {
    final page = FakePage(
      ['ZALOGUJ JAKO', 'Twoje usługi', 'Domeny'],
      scopes: {
        'GABINET': ['ZALOGUJ JAKO'],
        'Twoje usługi': ['Domeny'],
      },
    );
    expect(_names(await runAll(page, _walk('home'))), ['d']);
    expect(
      page.calls,
      contains(equals(['click', 'ZALOGUJ JAKO', false, <Request>[]])),
    );
    expect(page.calls, isNot(contains(equals(['goto', _root]))));
  });

  test('lands round-trips through the stored spec', () {
    for (final lands in ['home', _dash]) {
      final spec = _walk(lands);
      expect(spec.steps.first.lands, lands);
      expect(parse(spec.toJson()).toJson(), spec.toJson());
    }
    final plain = parse({
      'url': _shares,
      'name': 'n',
      'steps': [
        {'click': 'A'},
      ],
    });
    expect(plain.steps.single.lands, isNull);
    expect(plain.toJson()['steps'], [
      {'click': 'A'},
    ]);
  });
}
