// What the system prompt teaches Claude about screenshots.
//
// Incident (2026-11-27): asked for "screenshots with red arrow pointing to what
// to click for each step" of a 7-step panel guide, Claude shot only the start
// page. The old prompt said the browser "never ... logs in", which Claude read
// as "pages behind a login cannot be shot". The live check for the same shape
// is scripts/live_shots_check.py.

import 'package:draft_studio_server/src/prompts.dart';
import 'package:test/test.dart';

final _space = RegExp(r'\s+');
final _flat = systemPrompt.trim().split(_space).join(' ');

void _says(String text, List<String> parts) {
  for (final part in parts) {
    expect(text, contains(part));
  }
}

String _task(Map<String, Object?> capture, Map<String, Object?> error) =>
    fixTask(capture, error).trim().split(_space).join(' ');

List<Map<Object?, Object?>> _objects(Object? node) => switch (node) {
  final Map<Object?, Object?> map => [
    if (map['type'] == 'object') map,
    ...map.values.expand(_objects),
  ],
  final List<Object?> list => [...list.expand(_objects)],
  _ => const [],
};

void main() {
  test('pages behind a login are capturable', () {
    _says(_flat, [
      "keeps the author's login sessions",
      'pages behind a login ARE capturable',
    ]);
    // The wording that made Claude skip logged-in steps.
    expect(_flat, isNot(matches(r'never[^.]*logs? in')));
  });

  test('a step by step guide is one walkthrough', () {
    _says(_flat, [
      'is ONE walkthrough: one capture per step',
      'the same `walk` id',
      'the same start `url`',
      "each capture's `steps` are only the clicks since the previous capture",
      '`highlight` = the element this step tells the reader to click',
    ]);
  });

  test("the author's setup is run but never written", () {
    _says(_flat, [
      'start the walk at his URL',
      'never shot and never written into the text',
      "the author's instruction",
      '`fresh` true: a page the reader sees logged out',
      'Never click what ends, deletes, cancels or buys',
      '„ZAKOŃCZ UDOSTĘPNIANIE”',
    ]);
  });

  test("the login page is a fresh shot, never the walk's start", () {
    // Incident (2026-11-27): a login page shot ran as a session shot, so the
    // capture saw a login page and asked kuhy to log in, forever.
    _says(_flat, [
      'The login page itself is always a `fresh` capture',
      "never the walk's start `url`",
      'is taken logged out',
    ]);
  });

  test('targets are exact and icon buttons have a role', () {
    _says(_flat, [
      '`within` = the exact text of the group heading or table row',
      '`role` "button", `text` ""',
      'among ALL the buttons there, text buttons included: -1 for the last',
    ]);
  });

  test('every schema property is required, so sentinels fill them', () {
    final found = _objects([draftSchema, rewriteSchema, fixSchema]);
    expect(found, isNotEmpty);
    for (final object in found) {
      expect(
        {...object['required']! as List},
        {...(object['properties']! as Map).keys},
      );
    }
    expect((capture['properties']! as Map)['highlight'], aim);
  });

  test('a fix explains scopes and the seen surroundings', () {
    final task = _task({'key': 'a'}, {'error': 'ambiguous-target'});
    _says(task, [
      'same key, walk and url',
      '"heading | row text"',
      'into `within`, or pick it with `nth`',
      '`role` "button" with an empty `text`',
    ]);
  });

  test('identity switches get a wait only the target state shows', () {
    // Incident (2026-11-27): an impersonation lasts an hour, so a re-run had
    // no "ZALOGUJ JAKO" button to click.
    _says(_flat, [
      'may already be in effect when the browser starts',
      'ALWAYS follow it with a `wait`',
      'visible only in the target state',
      'cookie-consent accept',
      'account, tenant or workspace switch',
      'skips a click whose control is missing when that text is already there',
      'Never click an end-session control',
      'log out, end impersonation',
      '„ZAKOŃCZ UDOSTĘPNIANIE”',
    ]);
  });

  test('a fix never retargets an action button to unrelated text', () {
    final task = _task({'key': 'a'}, {'error': 'no-target'});
    _says(task, [
      'Never retarget the click of an action button',
      'an account number',
      'the browser skips that click by itself',
      'when none is listed, return the capture unchanged',
    ]);
  });

  test('no meta notes about missing screenshots', () {
    _says(_flat, [
      'Never write a note about a missing or unavailable screenshot',
      'leave the step text exactly as it is',
    ]);
    expect(_flat, isNot(contains('describe the step in words')));
  });

  test('alt describes the step and the old limits stay', () {
    _says(_flat, [
      '`alt`: what the shot shows at this step',
      'Never invent or guess a URL',
      'never types or submits',
      'asks the author before anything is sent',
    ]);
  });
}
