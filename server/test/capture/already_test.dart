/// A click whose target is gone because its state is already in effect.
///
/// kuhy's walk: goto shares, click "ZALOGUJ JAKO", wait "Domeny", shots. The
/// panel keeps the impersonation for an hour, so a later run starts in the
/// owner's view, where the button does not exist.
library;

import 'package:draft_studio_server/src/capture/already.dart';
import 'package:draft_studio_server/src/capture/errors.dart' as errors;
import 'package:draft_studio_server/src/capture/runner.dart';
import 'package:draft_studio_server/src/capture/spec.dart';
import 'package:draft_studio_server/src/capture/volatile.dart';
import 'package:test/test.dart';

import '../support/capture_fakes.dart';

const _shares = 'https://panel.example/your-data/shares';
const _root = 'https://panel.example/';
const _row = 'GABINET';
const _domeny = {'text': 'Domeny', 'within': 'Twoje usługi'};
// What the live no-target listed on the shares page in the owner's view.
const _ownerView = ['menu', '00:59:59', 'pomoc i kontakt z nami', 'Domeny'];
const _dashboard = (
  ['Domeny', 'Pulpit'],
  {
    'Twoje usługi': ['Pulpit', 'Domeny'],
  },
);

Map<String, Object?> _shot(String name, [Map<String, Object?>? more]) => {
  'shot': {'name': name, ...?more},
};

Spec _plan(List<Map<String, Object?>> after, [Object? click]) => parse({
  'url': _shares,
  'name': 'renew',
  'steps': [
    {
      'click': click ?? {'text': 'ZALOGUJ JAKO', 'within': _row},
    },
    ...after,
  ],
});

Spec _walk() => _plan([
  {'wait': 'Domeny'},
  _shot('dashboard', {'highlight': _domeny}),
]);

/// The shares page in the owner view: the share row and its button are gone.
FakePage _owner([
  Map<String, (List<String>, Map<String, List<String>>)>? pages,
]) => FakePage([..._ownerView], pages: pages);

Iterable<Object?> _verbs(FakePage page) => page.calls.map((c) => c.first);

List<List<Object?>> _gotos(FakePage page) =>
    page.calls.where((c) => c.first == 'goto').toList();

Iterable<String> _names(List<(String, Object)> shots) => shots.map((s) => s.$1);

final Matcher _noTarget = throwsA(isA<errors.NoTarget>());

void main() {
  test('the goal is the wait after the click and the next session shot', () {
    final spec = parse({
      'url': _shares,
      'name': 'w',
      'steps': [
        {'click': 'A'},
        {'wait': 'B'},
        _shot('x', {'fresh': true, 'url': _shares}),
        _shot('y', {'highlight': 'C'}),
        {'click': 'D'},
        _shot('z', {'highlight': 'E'}),
      ],
    });
    final steps = spec.plan();
    expect(steps[3].aim, isNotNull);
    expect(goal(steps, 0), ('B', steps[3].aim));
    expect(goal(steps, 4), (null, steps[5].aim));
    const click = Step('click', 'A');
    expect(goal(const [click, Step('click', 'B')], 0), (null, null));
    expect(goal(const [click, Step('wait', 'W'), Step('wait', 'V')], 0), (
      'W',
      null,
    ));
    // The plan ends first.
    expect(goal(const [click, Step('wait', 'W')], 0), ('W', null));
  });

  test('the goal is met on this page, so the click is skipped', () async {
    // No ZALOGUJ JAKO, no row.
    final page = FakePage(
      ['Domeny', 'menu'],
      scopes: {
        'Twoje usługi': ['Domeny'],
      },
    );
    expect(_names(await runAll(page, _walk())), ['dashboard']);
    // Nothing clicked, no second goto.
    expect(_verbs(page).skip(1), isNot(contains('click')));
    expect(_verbs(page).skip(1), isNot(contains('goto')));
  });

  test('the goal is met only on the origin root, after going there', () async {
    // "Domeny" is in the menu here, but the dashboard's group is not.
    final page = _owner({_root: _dashboard});
    expect(_names(await runAll(page, _walk())), ['dashboard']);
    expect(_gotos(page), [
      ['goto', _shares],
      ['goto', _root],
    ]);
    expect(_verbs(page), isNot(contains('click')));
    expect(page.where, _root);
  });

  test('a wait text only on the root is enough when no shot follows', () async {
    final spec = _plan([
      {'wait': 'Pulpit'},
      _shot('s', {'highlight': null}),
    ]);
    final page = _owner({
      _root: (['Pulpit'], {}),
    });
    expect(_names(await runAll(page, spec)), ['s']);
    expect(page.where, _root);
  });

  test('a shot aim alone decides when no wait follows', () async {
    final spec = _plan([
      _shot('s', {'highlight': _domeny}),
    ]);
    final shots = await runAll(_owner({_root: _dashboard}), spec);
    expect(_names(shots), ['s']);
    // The group heading is missing there too.
    await expectLater(
      runAll(
        _owner({
          _root: (['Domeny'], {}),
        }),
        spec,
      ),
      throwsA(
        isA<errors.NoTarget>().having(
          (e) => (e.extra['step'], e.extra['text']),
          'where',
          (0, _row),
        ),
      ),
    );
  });

  test('an ambiguous highlight counts as present and the shot says', () async {
    final spec = _plan([
      {'wait': 'Domeny'},
      _shot('s', {'highlight': 'Domeny'}),
    ]);
    final page = FakePage(['Domeny', 'Domeny']);
    await expectLater(
      runAll(page, spec),
      throwsA(
        isA<errors.Ambiguous>().having((e) => e.extra['step'], 'step', 2),
      ),
    );
    expect(_verbs(page), isNot(contains('click')));
  });

  test('a goal met nowhere is a no-target with the first page seen', () async {
    // The root shows no "Domeny" either.
    final page = _owner({
      _root: (['Pulpit'], {}),
    });
    await expectLater(
      runAll(page, _walk()),
      throwsA(
        isA<errors.NoTarget>().having((e) => e.extra, 'extra', {
          'step': 0,
          'text': _row,
          'seen': ['menu', '00:59:59'],
        }),
      ),
    );
    expect(page.calls, contains(equals(['goto', _root])));
    expect(_verbs(page), isNot(contains('click')));
  });

  test('a goal not met on the root itself does not reload it', () async {
    final page = FakePage(['menu'], redirects: {_shares: _root});
    await expectLater(runAll(page, _walk()), _noTarget);
    expect(_gotos(page), [
      ['goto', _shares],
    ]);
  });

  test('nothing after the click to tell the state apart: no-target', () async {
    for (final after in <List<Map<String, Object?>>>[
      [],
      [
        {'click': 'Domeny'},
      ],
      [_shot('s')],
    ]) {
      final page = _owner({_root: _dashboard});
      await expectLater(runAll(page, _plan(after)), _noTarget);
      expect(page.calls, isNot(contains(equals(['goto', _root]))));
    }
  });

  test('an ambiguous click target is never skipped', () async {
    final page = FakePage(
      ['ZALOGUJ', 'ZALOGUJ', 'Domeny'],
      scopes: {
        'Twoje usługi': ['Domeny'],
      },
    );
    final spec = _plan([
      {'wait': 'Domeny'},
    ], 'ZALOGUJ');
    await expectLater(runAll(page, spec), throwsA(isA<errors.Ambiguous>()));
  });

  test('a present button is still clicked', () async {
    final page = FakePage(
      ['ZALOGUJ JAKO', 'Domeny'],
      scopes: {
        _row: ['ZALOGUJ JAKO'],
        'Twoje usługi': ['Domeny'],
      },
    );
    expect(_names(await runAll(page, _walk())), ['dashboard']);
    expect(
      page.calls,
      contains(equals(['click', 'ZALOGUJ JAKO', false, <Request>[]])),
    );
  });
}
