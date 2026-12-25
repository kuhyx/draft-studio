/// The deterministic fake behind tests and the e2e, and the adapter picker.
library;

import 'package:draft_studio_server/src/claude.dart';
import 'package:draft_studio_server/src/claude_fake.dart';
import 'package:draft_studio_server/src/env.dart';
import 'package:draft_studio_server/src/errors.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:test/test.dart';

import 'support/claude_ctx.dart';
import 'support/temp.dart';

Future<String> _rw(Context context) async =>
    (await FakeClaude().rewrite(context))['replacement']! as String;

void main() {
  setUp(ownEnvironment);
  final f = FakeClaude();
  const qa = <String, Object?>{'q': 'a', 'a': 'b'};

  test('intake rounds and language', () async {
    final first = await f.intake(
      ctx(brief: 'Napisz maila do właściciela', lang: ''),
    );
    expect(first['lang'], 'pl');
    expect(first['questions'], hasLength(2));
    expect((await f.intake(ctx(intake: [qa, qa])))['questions'], isEmpty);
    final two = ctx(brief: 'mail [2rounds]', intake: [qa, qa]);
    expect((await f.intake(two))['questions'], hasLength(1));
    expect((await f.intake(ctx(brief: 'x [noq]')))['questions'], isEmpty);
    expect((await f.intake(ctx(brief: 'hello', lang: '')))['lang'], 'en');
    expect((await f.intake(ctx(brief: 'hello', lang: 'de')))['lang'], 'de');
  });

  test('draft, ask and rewrite', () async {
    final d = await f.draft(
      ctx(
        kind: 'mail',
        intake: [
          {'q': 'Who?', 'a': 'Bob'},
        ],
      ),
    );
    expect(d['text'], contains('Bob'));
    expect(d['subject'], isNotEmpty);
    expect((await f.draft(ctx()))['subject'], '');
    expect(
      (await f.draft(ctx(kind: 'mail', lang: '')))['subject'],
      contains('[en]'),
    );
    expect(
      await f.ask(ctx(sel: (0, 5), instruction: 'why?', lang: 'pl')),
      startsWith('[pl]'),
    );
    expect(await _rw(ctx(sel: (0, 5))), 'Hello rewritten');
    expect(await _rw(ctx(sel: (0, 5), instruction: 'shout')), 'HELLO');
    const three = 'one two three';
    expect(await _rw(ctx(text: three, sel: (0, 13))), 'one 2 three better');
    expect(
      await _rw(
        ctx(text: three, sel: (0, 13), instruction: 'lang', lang: 'pl'),
      ),
      '[pl] one two three',
    );
    expect(await _rw(ctx(previous: 'a b c')), 'a b');
    expect(await _rw(ctx(previous: 'a')), 'a revised');
    await expectLater(
      f.ask(ctx(sel: (0, 5), instruction: '[fail]')),
      throwsA(isA<ClaudeError>()),
    );
    await expectLater(
      f.draft(ctx(brief: '[fail]')),
      throwsA(isA<ClaudeError>()),
    );
  });

  test('invents an image on request', () async {
    expect(
      await _rw(ctx(sel: (0, 5), instruction: '[fakeimg]')),
      'Hello rewritten\n\n![](assets/$fakeImage)',
    );
    expect(
      (await f.draft(ctx(brief: 'note [fakeimg]')))['text'],
      endsWith('![](assets/$fakeImage)'),
    );
    expect((await f.draft(ctx()))['text'], isNot(contains('assets/')));
  });

  test('[shot] asks for the first URL', () async {
    const how = 'Open https://a.b/x. Click „Menu” then „Save”';
    final draft = await f.draft(ctx(brief: '[shot] $how'));
    expect(draft['text'], endsWith('[[[IMG:$shotKey]]]'));
    final shot = (draft['captures']! as List).single as Json;
    expect(shot['url'], 'https://a.b/x');
    expect(shot['highlight'], 'Save');
    expect(shot['steps'], hasLength(2));
    final span = await f.rewrite(ctx(text: how, instruction: '[shot]'));
    expect(span['replacement'], '$how\n\n[[[IMG:$shotKey]]]');
    final none = await f.rewrite(ctx(instruction: '[shot]'));
    expect(none, {'replacement': 'Hello world', 'captures': <Object?>[]});
    expect(shotRequest('x', 'http://h/y,').single['alt'], 'page');
  });

  test('[walk] turns steps into one walkthrough', () async {
    const span =
        'Start\nSee https://a.b/login.\nClick „Add” w „Users”\nThen ⋮ w „Bob”';
    const how = '[walk] http://my.host/panel; „Admin”';
    final out = await f.rewrite(ctx(text: span, instruction: how));
    expect(out['replacement'], contains('[[[IMG:shot-3]]]'));
    final [fresh, first, second] = (out['captures']! as List).cast<Json>();
    expect(fresh['fresh'], isTrue);
    expect(fresh['url'], 'https://a.b/login');
    expect(first['url'], 'http://my.host/panel');
    expect((first['steps']! as List).single, containsPair('text', 'Admin'));
    expect(first['highlight'], containsPair('within', 'Users'));
    expect((second['steps']! as List).single, containsPair('text', 'Add'));
    expect(second['highlight'], {
      'text': '',
      'role': 'button',
      'within': 'Bob',
      'nth': -1,
    });
    final (kept, shots) = walkRequest('a', 'no url');
    expect((kept, shots), ('a', shots));
    expect(shots, isEmpty);
  });

  test('fixCapture swaps in the label it folds to', () async {
    final capture = <String, Object?>{
      'key': 'k',
      'steps': [
        {'text': 'zapisz zmiany', 'within': 'x'},
      ],
      'highlight': {'text': 'y', 'within': 'zapisz zmiany'},
    };
    final out = await f.fixCapture(ctx(), capture, {
      'text': 'zapisz zmiany',
      'seen': ['Zapisź zmiany'],
    });
    expect(out['steps'], [
      {'text': 'Zapisź zmiany', 'within': 'x'},
    ]);
    expect(out['highlight'], {'text': 'y', 'within': 'Zapisź zmiany'});
    expect(await f.fixCapture(ctx(), capture, {'text': 'nope'}), capture);
    expect(fold('Łódź é'), 'lodz e');
  });

  test('[slow] stalls', () async {
    environment['DRAFT_STUDIO_FAKE_SLOW'] = '7';
    final slept = <Duration>[];
    final slow = FakeClaude(sleep: (d) async => slept.add(d));
    await slow.ask(ctx(sel: (0, 1), instruction: '[slow] hi'));
    environment.remove('DRAFT_STUDIO_FAKE_SLOW');
    await slow.draft(ctx(brief: '[slow]'));
    expect(slept, const [Duration(seconds: 7), Duration(seconds: 5)]);
  });

  test('makeClaude picks by the environment', () {
    environment['DRAFT_STUDIO_CLAUDE'] = 'fake';
    expect(makeClaude(), isA<FakeClaude>());
    environment['DRAFT_STUDIO_CLAUDE'] = 'cli';
    environment['DRAFT_STUDIO_CLAUDE_BIN'] = '/x/claude';
    expect((makeClaude() as CliClaude).binary, '/x/claude');
    environment
      ..remove('DRAFT_STUDIO_CLAUDE')
      ..remove('DRAFT_STUDIO_CLAUDE_BIN')
      ..['HOME'] = '/home/u';
    expect((makeClaude() as CliClaude).binary, '/home/u/.local/bin/claude');
    environment['DRAFT_STUDIO_CLAUDE'] = 'bogus';
    expect(makeClaude, throwsA(isA<ValueError>()));
  });

  test('a set but empty DRAFT_STUDIO_CLAUDE is refused, like in Python', () {
    environment['DRAFT_STUDIO_CLAUDE'] = '';
    expect(makeClaude, throwsA(isA<ValueError>()));
  });
}
