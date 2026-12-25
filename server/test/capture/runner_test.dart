/// The capture run over a fake page: steps, refusals, grants, login detection.
library;

import 'package:draft_studio_server/src/capture/errors.dart' as errors;
import 'package:draft_studio_server/src/capture/page.dart';
import 'package:draft_studio_server/src/capture/runner.dart';
import 'package:draft_studio_server/src/capture/spec.dart';
import 'package:draft_studio_server/src/capture/volatile.dart';
import 'package:test/test.dart';

import '../support/capture_fakes.dart';

const _png = [0x89, 0x50, 0x4E, 0x47];

Spec _spec(List<Map<String, Object?>> steps, {String? highlight = 'Done'}) =>
    parse({
      'url': 'https://site.example/',
      'name': 's',
      'steps': steps,
      'highlight': highlight,
    });

Matcher _needs(void Function(errors.NeedsPermission e) check) => throwsA(
  isA<errors.NeedsPermission>().having(
    (e) {
      check(e);
      return true;
    },
    'checked',
    isTrue,
  ),
);

Matcher _fails<T extends errors.CaptureError>(Map<String, Object?> extra) =>
    throwsA(isA<T>().having((e) => e.extra, 'extra', extra));

Iterable<Object?> _verbs(FakePage page) => page.calls.map((c) => c.first);

void main() {
  test('steps run, then highlight and shot', () async {
    final page = FakePage(['Domeny', 'Lista', 'Done']);
    final spec = _spec([
      {'click': 'Domeny'},
      {'wait': 'Lista'},
    ]);
    expect(await run(page, spec), _png);
    expect(page.calls, [
      ['goto', 'https://site.example/'],
      ['click', 'Domeny', false, <Request>[]],
      ['highlight', 'Done'],
      ['shot'],
      ['clear'],
    ]);
  });

  test('no highlight', () async {
    final page = FakePage([]);
    await run(page, _spec([], highlight: null));
    expect(_verbs(page), contains('shot'));
    expect(_verbs(page), isNot(contains('highlight')));
  });

  test('a phone spec emulates before it navigates', () async {
    final page = FakePage([]);
    final spec = parse({
      'url': 'https://site.example/',
      'name': 's',
      'device': 'phone',
    });
    await run(page, spec);
    expect(page.calls.first, ['emulate', 'phone']);
  });

  test(
    'a deny-listed click needs permission with a highlighted shot',
    () async {
      final page = FakePage(['Zapłać', 'Done']);
      await expectLater(
        run(
          page,
          _spec([
            {'click': 'Zapłać'},
          ]),
        ),
        _needs((e) {
          expect((e.step, e.reason, e.detail), (0, 'deny-list', 'zaplac'));
          expect(e.shot, _png);
        }),
      );
      expect(_verbs(page), isNot(contains('click')));
      expect(page.calls.sublist(page.calls.length - 3), [
        ['highlight', 'Zapłać'],
        ['shot'],
        ['clear'],
      ]);
    },
  );

  test('a click grant lets the click through but not its post', () async {
    const post = ('POST', 'https://site.example/pay');
    final page = FakePage(
      ['Zapłać', 'Done'],
      effects: {
        'Zapłać': [post],
      },
    );
    await expectLater(
      run(
        page,
        _spec([
          {'click': 'Zapłać'},
        ]),
        grants: const [Grant(0, click: true)],
      ),
      _needs((e) {
        expect(e.reason, 'request');
        expect(e.blocked, [post]);
        expect(e.detail, 'POST https://site.example/pay');
      }),
    );
  });

  test('a request grant allows that request on that step only', () async {
    const post = ('POST', 'https://site.example/api');
    final page = FakePage(
      ['Send', 'Again', 'Done'],
      effects: {
        'Send': [post],
        'Again': [post],
      },
    );
    await expectLater(
      run(
        page,
        _spec([
          {'click': 'Send'},
          {'click': 'Again'},
        ]),
        grants: const [
          Grant(0, click: false, requests: [post]),
        ],
      ),
      _needs((e) => expect(e.step, 1)),
    );
    expect(
      page.calls,
      contains(
        equals([
          'click',
          'Send',
          false,
          [post],
        ]),
      ),
    );
  });

  test('a denial wins over a grant of the same request', () async {
    const post = ('POST', 'https://site.example/api');
    final page = FakePage(
      ['Send', 'Done'],
      effects: {
        'Send': [post],
      },
    );
    final png = await run(
      page,
      _spec([
        {'click': 'Send'},
      ]),
      grants: const [
        Grant(0, click: true, requests: [post]),
      ],
      denials: const [
        Denial(0, click: false, requests: [post]),
      ],
    );
    expect(png, _png);
    // Not allowed, so the page fails it; it just no longer stops the run.
    expect(page.calls, contains(equals(['click', 'Send', true, <Request>[]])));
  });

  test('a blocked form submit is its own reason', () async {
    const submitted = (submit, 'https://site.example/f');
    final spec = _spec([
      {'click': 'Go'},
    ]);
    var page = FakePage(
      ['Go', 'Done'],
      effects: {
        'Go': [('POST', 'https://x/'), submitted],
      },
    );
    await expectLater(
      run(page, spec),
      _needs((e) {
        expect(e.reason, 'form-submit');
        expect(e.detail, 'SUBMIT https://site.example/f');
      }),
    );
    page = FakePage(
      ['Go', 'Done'],
      effects: {
        'Go': [submitted],
      },
    );
    expect(await run(page, spec, grants: const [Grant(0, click: true)]), _png);
  });

  test('a submit pair in a grant never becomes an allowed request', () async {
    const submitted = (submit, 'https://site.example/f');
    final page = FakePage(
      ['Go', 'Done'],
      effects: {
        'Go': [submitted],
      },
    );
    await expectLater(
      run(
        page,
        _spec([
          {'click': 'Go'},
        ]),
        grants: const [
          Grant(0, click: false, requests: [submitted]),
        ],
      ),
      _needs((e) => expect(e.reason, 'form-submit')),
    );
    expect(page.calls, contains(equals(['click', 'Go', false, <Request>[]])));
  });

  test('a refusal shot survives a vanished target', () async {
    final page = FakePage(['Kup'])..highlightOk = false;
    await expectLater(
      run(
        page,
        _spec([
          {'click': 'Kup'},
        ]),
      ),
      throwsA(isA<errors.NeedsPermission>()),
    );
    expect(page.calls.sublist(page.calls.length - 2), [
      ['shot'],
      ['clear'],
    ]);
  });

  test('a click target must be unique', () async {
    final spec = _spec([
      {'click': 'Domeny'},
    ]);
    await expectLater(
      run(FakePage([]), spec),
      _fails<errors.NoTarget>({
        'step': 0,
        'text': 'Domeny',
        'seen': <String>[],
      }),
    );
    await expectLater(
      run(FakePage(['Domeny', 'Domeny']), spec),
      _fails<errors.Ambiguous>({
        'step': 0,
        'text': 'Domeny',
        'count': 2,
        'seen': ['near Domeny', 'near Domeny'],
      }),
    );
  });

  test('wait and highlight misses are named', () async {
    await expectLater(
      run(
        FakePage([]),
        _spec([
          {'wait': 'Lista'},
        ]),
      ),
      _fails<errors.NoTarget>({'step': 0, 'text': 'Lista', 'seen': <String>[]}),
    );
    await expectLater(
      run(FakePage([]), _spec([])),
      _fails<errors.NoTarget>({
        'step': null,
        'text': 'Done',
        'seen': <String>[],
      }),
    );
  });

  test('a login page after navigation or a click', () async {
    final page = FakePage([])..password = true;
    await expectLater(
      run(page, _spec([])),
      _fails<errors.LoginRequired>({
        'origin': 'https://site.example',
        'url': 'https://site.example/',
      }),
    );
    await expectLater(
      run(
        FakePage(['Login', 'Done']),
        _spec([
          {'click': 'Login'},
        ]),
      ),
      throwsA(isA<errors.LoginRequired>()),
    );
  });

  test('a blocked preflight card names the write it announces', () async {
    // From test_capture_announces.py: aligned index by index with `blocked`.
    const same = ('POST', 'https://site.example/api/track');
    const preChat = ('OPTIONS', 'https://chat.site.example/request');
    const preLater = ('OPTIONS', 'https://api.site.example/later');
    final spec = _spec([
      {'click': 'Domeny'},
    ]);
    FakePage page(List<Request> sent) =>
        FakePage(['Domeny', 'Done'], effects: {'Domeny': sent})
          ..announce = {preChat: 'POST', preLater: 'PUT', same: 'PATCH'};
    await expectLater(
      run(page([same, preChat]), spec),
      _needs((e) => expect(e.announces, [null, 'POST'])),
    );
    // A denial drops an entry and the two lists stay aligned.
    await expectLater(
      run(
        page([preChat, preLater, same]),
        spec,
        denials: const [
          Denial(0, click: false, requests: [preChat]),
        ],
      ),
      _needs((e) {
        expect(e.blocked, [preLater, same]);
        expect(e.announces, ['PUT', null]);
      }),
    );
    await expectLater(
      run(
        FakePage(['Zapłać', 'Done'])..announce = {preChat: 'POST'},
        _spec([
          {'click': 'Zapłać'},
        ]),
      ),
      _needs((e) {
        expect(e.blocked, isEmpty);
        expect(e.announces, isEmpty);
      }),
    );
  });
}
