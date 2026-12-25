/// The `type` step in a run: asked once like a click on a field, never into a
/// password. Its parsing and its CDP side are tested with spec and page.
library;

import 'package:draft_studio_server/src/capture/errors.dart' as errors;
import 'package:draft_studio_server/src/capture/runner.dart';
import 'package:draft_studio_server/src/capture/spec.dart';
import 'package:draft_studio_server/src/capture/volatile.dart';
import 'package:test/test.dart';

import '../support/capture_fakes.dart';

const _url = 'https://business.example/add';
const _search = 'Wpisz nazwę firmy';
const _query = 'Gabinet Psychologiczny Kalisz';
const _suggest = ('POST', 'https://business.example/api/suggest');

Spec _walk() => parse({
  'url': _url,
  'name': 'claim',
  'steps': [
    {
      'type': {'into': _search, 'text': '  $_query '},
    },
    {'wait': 'Czaszkowska'},
    {
      'shot': {'name': 'results', 'highlight': 'Czaszkowska'},
    },
  ],
});

FakePage _page() =>
    FakePage([_search, 'Czaszkowska'])..fields = {_search: 'field'};

Iterable<Object?> _verbs(FakePage page) => page.calls.map((c) => c.first);

Iterable<String> _names(List<(String, Object)> shots) => shots.map((s) => s.$1);

void main() {
  test('typing is asked once, then types and shoots', () async {
    var page = _page();
    await expectLater(
      runAll(page, _walk()),
      throwsA(
        isA<errors.NeedsPermission>()
            .having((e) => (e.step, e.reason), 'why', (0, 'input'))
            .having((e) => e.blocked, 'blocked', isEmpty),
      ),
    );
    expect(_verbs(page), isNot(contains('type')));
    page = _page();
    final shots = await runAll(
      page,
      _walk(),
      grants: const [Grant(0, click: true)],
    );
    expect(_names(shots), ['results']);
    expect(
      page.calls,
      contains(equals(['type', _search, _query, <Request>[]])),
    );
    expect(page.calls, contains(equals(['highlight', 'Czaszkowska'])));
  });

  test("a write the typing sends is asked like a click's", () async {
    FakePage page() => _page()..effects['type:$_query'] = [_suggest];
    await expectLater(
      runAll(page(), _walk(), grants: const [Grant(0, click: true)]),
      throwsA(
        isA<errors.NeedsPermission>()
            .having((e) => e.reason, 'reason', 'request')
            .having((e) => e.blocked, 'blocked', [_suggest]),
      ),
    );
    final shots = await runAll(
      page(),
      _walk(),
      grants: const [
        Grant(0, click: true, requests: [_suggest]),
      ],
    );
    expect(_names(shots), ['results']);
  });

  test('a denied type step ends the walk with the field outlined', () async {
    final page = _page();
    final shots = await runAll(
      page,
      _walk(),
      denials: const [Denial(0, click: true)],
    );
    expect(_names(shots), ['results']);
    expect(page.calls, contains(equals(['highlight', _search])));
    expect(_verbs(page), isNot(contains('type')));
  });

  for (final (kind, why) in [('secret', 'secret'), (null, 'not-a-field')]) {
    test('never types into a $why, granted or not', () async {
      final page = _page()..fields = {_search: ?kind};
      await expectLater(
        runAll(page, _walk(), grants: const [Grant(0, click: true)]),
        throwsA(
          isA<errors.NotTypable>().having((e) => e.extra, 'extra', {
            'step': 0,
            'text': _search,
            'why': why,
          }),
        ),
      );
      expect(_verbs(page), isNot(contains('type')));
    });
  }
}
