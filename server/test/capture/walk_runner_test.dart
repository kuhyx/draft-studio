/// A walkthrough over a fake page: one run, ordered shots, fresh (logged-out)
/// shots, scoped aims.
library;

import 'package:draft_studio_server/src/capture/errors.dart' as errors;
import 'package:draft_studio_server/src/capture/runner.dart';
import 'package:draft_studio_server/src/capture/spec.dart';
import 'package:draft_studio_server/src/capture/volatile.dart';
import 'package:test/test.dart';

import '../support/capture_fakes.dart';

const _main = 'https://panel.example/your-data/shares';
const _login = 'https://panel.example/security/login';
const _dash = 'https://panel.example/dashboard';
// Where a session walk of the login URL starts.
const _root = 'https://panel.example/';
const _row = 'GABINET';
const _impersonate = ('POST', 'https://panel.example/api/impersonate');
const Map<String, String> _zaloguj = {'text': 'ZALOGUJ JAKO', 'within': _row};
const Map<String, String> _domeny = {
  'text': 'Domeny',
  'within': 'Twoje usługi',
};
const Map<String, Object> _more = {
  'role': 'button',
  'within': 'kaliszpsycholog.pl',
  'nth': -1,
};

Spec _of(String url, List<Map<String, Object?>> steps, [String name = 'w']) =>
    parse({'url': url, 'name': name, 'steps': steps});

Map<String, Object?> _shot(String name, [Map<String, Object?>? more]) => {
  'shot': {'name': name, ...?more},
};

Spec _walk() => _of(_main, [
  _shot('login', {'fresh': true, 'url': _login}),
  {'click': _zaloguj},
  _shot('dashboard', {'highlight': _domeny}),
  {'click': _domeny},
  _shot('domains', {'highlight': _more}),
  {'click': _more},
  _shot('menu', {'highlight': 'Odnów'}),
], 'renew');

FakePage _panel() => FakePage(
  ['Odnów', 'Domeny', 'Domeny'],
  effects: {
    'ZALOGUJ JAKO': [_impersonate],
  },
  scopes: {
    _row: ['ZALOGUJ JAKO', 'ZAKOŃCZ UDOSTĘPNIANIE'],
    'Twoje usługi': ['Pulpit', 'Domeny'],
    'kaliszpsycholog.pl': ['Szczegóły', 'btn:more'],
  },
);

Iterable<String> _names(List<(String, Object)> shots) => shots.map((s) => s.$1);

Iterable<Object?> _verbs(FakePage page) => page.calls.map((c) => c.first);

Spec _loginWalk([List<Map<String, Object?>> steps = const []]) => _of(_login, [
  _shot('login', {'highlight': null}),
  ...steps,
], 'guide');

void main() {
  test(
    'the impersonation post is asked once, then one run shoots all',
    () async {
      await expectLater(
        runAll(_panel(), _walk()),
        throwsA(
          isA<errors.NeedsPermission>()
              .having((e) => e.step, 'step', 1)
              .having((e) => e.reason, 'reason', 'request')
              .having((e) => e.blocked, 'blocked', [_impersonate])
              .having((e) => _names(e.taken), 'taken', ['login']),
        ),
      );
      final page = _panel();
      final shots = await runAll(
        page,
        _walk(),
        grants: const [
          Grant(1, click: true, requests: [_impersonate]),
        ],
      );
      expect(_names(shots), ['login', 'dashboard', 'domains', 'menu']);
      expect(page.calls, [
        ['goto', _main],
        ['fresh'],
        ['goto', _login],
        ['shot'],
        ['clear'],
        ['unfresh'],
        [
          'click',
          'ZALOGUJ JAKO',
          true,
          [_impersonate],
        ],
        ['highlight', 'Domeny'],
        ['shot'],
        ['clear'],
        ['click', 'Domeny', false, <Request>[]],
        ['highlight', 'btn:more'],
        ['shot'],
        ['clear'],
        ['click', 'btn:more', false, <Request>[]],
        ['highlight', 'Odnów'],
        ['shot'],
        ['clear'],
      ]);
    },
  );

  test('end share in the row is never clicked', () async {
    final spec = _of(_main, [
      {
        'click': {'text': 'ZAKOŃCZ UDOSTĘPNIANIE', 'within': _row},
      },
    ]);
    final page = _panel();
    await expectLater(
      run(page, spec),
      throwsA(
        isA<errors.NeedsPermission>().having(
          (e) => (e.reason, e.detail),
          'why',
          ('deny-list', 'zakoncz udostepnianie'),
        ),
      ),
    );
    expect(_verbs(page), isNot(contains('click')));
  });

  test(
    'a fresh shot of a login page is no login stop, the session is',
    () async {
      var spec = _of(_login, [
        _shot('a', {'fresh': true, 'url': _login}),
      ]);
      // Aimed at: kuhy's step "screenshot of the login page".
      expect(_names(await runAll(FakePage([]), spec)), ['a']);
      spec = _of(_main, [
        {'goto': _login},
        _shot('a'),
      ]);
      await expectLater(
        runAll(FakePage([]), spec),
        throwsA(isA<errors.LoginRequired>()),
      );
    },
  );

  test('a denied click keeps earlier shots and outlines its target', () async {
    // The POST stays blocked; the walk goes on.
    var shots = await runAll(
      _panel(),
      _walk(),
      denials: const [
        Denial(1, click: false, requests: [_impersonate]),
      ],
    );
    expect(_names(shots), ['login', 'dashboard', 'domains', 'menu']);
    final spec = _of(_main, [
      _shot('a'),
      {'click': 'Usuń'},
      _shot('b', {'fresh': true, 'url': _login}),
      _shot('c'),
      _shot('d'),
    ]);
    final page = FakePage(['Usuń']);
    const deny = [Denial(1, click: true)];
    shots = await runAll(page, spec, denials: deny);
    expect(_names(shots), ['a', 'c']);
    expect(page.calls, contains(equals(['highlight', 'Usuń'])));
    expect(_verbs(page), isNot(contains('click')));
    final tail = _of(_main, [
      _shot('a'),
      {'click': 'Usuń'},
    ]);
    shots = await runAll(FakePage(['Usuń']), tail, denials: deny);
    expect(_names(shots), ['a']);
  });

  test('scope and ambiguity errors carry what was seen', () async {
    Future<errors.CaptureError> fails(Object aim, FakePage page) async {
      final spec = _of(_main, [
        _shot('a', {'highlight': aim}),
      ]);
      try {
        await runAll(page, spec);
      } on errors.CaptureError catch (e) {
        return e;
      }
      throw StateError('no error');
    }

    var err = await fails({'text': 'Domeny', 'within': 'Nie ma'}, _panel());
    expect(err.code, 'no-target');
    expect(err.extra, {
      'step': 0,
      'text': 'Nie ma',
      'seen': ['Odnów', 'Domeny'],
    });
    err = await fails(_zaloguj, _panel()..anchorCount[_row] = 2);
    expect(err.code, 'ambiguous-target');
    expect(err.extra, {
      'step': 0,
      'text': _row,
      'count': 2,
      'seen': <String>[],
    });
    err = await fails('Domeny', _panel());
    expect(err.extra, {
      'step': 0,
      'text': 'Domeny',
      'count': 2,
      'seen': ['near Domeny', 'near Domeny'],
    });
    final nth = _of(_main, [
      _shot('a', {
        'highlight': {'text': 'Domeny', 'nth': 2},
      }),
    ]);
    // An ordinal among exact matches is unique.
    expect(_names(await runAll(_panel(), nth)), ['a']);
  });

  test('marks are resolved first, then drawn together', () async {
    final spec = _of(_main, [
      _shot('a', {
        'highlight': [
          {'at': 'Odnów', 'label': '1'},
          {'at': 'Pulpit', 'label': '2'},
        ],
      }),
    ]);
    var page = FakePage(['Odnów', 'Pulpit']);
    expect(_names(await runAll(page, spec)), ['a']);
    expect(_verbs(page), ['goto', 'mark', 'shot', 'clear']);
    page = FakePage(['Odnów']);
    await expectLater(runAll(page, spec), throwsA(isA<errors.NoTarget>()));
    expect(_verbs(page), isNot(contains('mark')));
  });

  test('legacy highlight errors keep step null', () async {
    final spec = parse({'url': _main, 'name': 'w', 'highlight': 'Domeny'});
    await expectLater(
      run(FakePage(['Domeny', 'Domeny']), spec),
      throwsA(
        isA<errors.Ambiguous>().having((e) => e.extra['step'], 'step', isNull),
      ),
    );
  });

  test('a walk that starts at the login page shoots it logged out', () async {
    // The site sends a logged-in session to the dashboard.
    final page = FakePage([], redirects: {_login: _dash});
    expect(_names(await runAll(page, _loginWalk())), ['login']);
    expect(page.calls, [
      ['fresh'],
      ['goto', _login],
      ['shot'],
      ['clear'],
      ['unfresh'],
    ]);
  });

  test('the session follows after the login shot', () async {
    final page = FakePage(['Domeny'], redirects: {_root: _dash});
    final spec = _loginWalk([
      {'click': 'Domeny'},
      _shot('next', {'highlight': null}),
    ]);
    expect(_names(await runAll(page, spec)), ['login', 'next']);
    expect(page.calls.sublist(0, 6), [
      ['fresh'],
      ['goto', _login],
      ['shot'],
      ['clear'],
      ['unfresh'],
      ['goto', _root],
    ]);
    expect(page.where, _dash);
  });

  test(
    'a logged-out session still asks for the login after its shot',
    () async {
      // The site shows the login page again.
      final page = FakePage(['Domeny'], redirects: {_root: _login});
      await expectLater(
        runAll(
          page,
          _loginWalk([
            {'click': 'Domeny'},
          ]),
        ),
        throwsA(
          isA<errors.LoginRequired>()
              .having((e) => e.extra, 'extra', {
                'origin': 'https://panel.example',
                'url': _login,
              })
              .having((e) => _names(e.taken), 'taken', ['login']),
        ),
      );
      expect(_verbs(page), contains('shot'));
    },
  );

  test('a click on the login url before any shot needs the login', () async {
    final page = FakePage(['Domeny'], redirects: {_root: _login});
    final spec = _of(_login, [
      {'click': 'Domeny'},
      _shot('s'),
    ], 'g');
    await expectLater(runAll(page, spec), throwsA(isA<errors.LoginRequired>()));
    expect(_verbs(page), isNot(contains('fresh')));
  });

  test('a plain page that lands on a login page needs the login', () async {
    final page = FakePage([], redirects: {_main: _login});
    await expectLater(
      runAll(page, _of(_main, [_shot('s')], 'g')),
      throwsA(
        isA<errors.LoginRequired>().having(
          (e) => e.extra['origin'],
          'origin',
          'https://panel.example',
        ),
      ),
    );
  });

  test('a lone screenshot of a login url is taken logged out', () async {
    final page = FakePage([], redirects: {_login: _dash});
    final spec = parse({'url': _login, 'name': 'login'});
    expect(await run(page, spec), [0x89, 0x50, 0x4E, 0x47]);
    expect(page.calls.first, ['fresh']);
  });
}
