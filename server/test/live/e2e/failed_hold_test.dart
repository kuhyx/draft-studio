/// `tests/e2e/test_failed_hold.py`: a proposal whose screenshots all failed is
/// held with a card (never a text-only diff); one that lacks some of them
/// shows a glyph. The old pictures stay in both.
@Tags(['live'])
library;

import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/shotreq.dart' show marker;

import '../../support/held_rig.dart' show save, url;
import 'cardenv.dart';
import 'paint.dart';

const _old1 = '![Jeden](assets/old-1.png)';
const _old2 = '![Dwa](assets/old-2.png)';
const _guide = '$save\n\n$_old1\n\nKrok dwa.\n\n$_old2';

/// `danger` of the design system's palette.
const _danger = (0xE2, 0x58, 0x5F);

/// A standalone capture: click [text] on the page, frame it.
Json _shot(String key, String text) {
  final aim = <String, Object?>{
    'text': text,
    'role': '',
    'within': '',
    'nth': 0,
  };
  return {
    'key': key,
    'walk': '',
    'fresh': false,
    'url': url,
    'steps': [
      <String, Object?>{'kind': 'click', ...aim},
    ],
    'highlight': aim,
    'alt': key.toUpperCase(),
  };
}

/// Claude's answer: the step text, then each shot's marker line.
Json _reply(List<Json> captures) => {
  'replacement': [
    'Krok.',
    for (final capture in captures) marker('${capture['key']}'),
  ].join('\n\n'),
  'captures': captures,
};

void main() {
  late CardEnv card;
  setUpAll(() async {
    card = await CardEnv.start();
    card.launcher.make = () => BigShot(['Zapisz']);
  });
  tearDownAll(() async => await card.close());

  Future<Draft> held(String id) async =>
      (await card.env.server.get('/api/drafts/$id/held'))! as Draft;

  test('every shot failed: a card holds it and the old images stay', () async {
    final env = card.env;
    final b = env.b;
    card.claude.onRewrite = () =>
        _reply([_shot('a', 'Nic'), _shot('b', 'Nigdzie')]);
    final id = await heldDraft(env, _guide, 'popraw');
    Future<Draft> onlyHold() async {
      final [hold as Draft] = (await held(id))['held']! as List<Object?>;
      return hold;
    }

    final hold = await onlyHold();
    expect(
      [
        for (final f in hold['failed']! as List<Object?>)
          (f! as Draft)['reason'],
      ],
      ['no-target', 'no-target'],
    );
    expect(hold['requests'], isEmpty);
    final place = boxOf(await b.find('#held-${hold['id']}'));
    bool inCard(Node n) =>
        n.x >= place.x &&
        n.x + n.w <= place.x + place.w &&
        n.y >= place.y &&
        n.y + n.h <= place.y + place.h;
    final rows = [
      for (final n in await b.all(label: 'no-target', contains: true)) n.name,
    ];
    expect(rows, ['a no-target', 'b no-target']);
    final buttons = [
      for (final n in await b.all(role: 'button'))
        if (inCard(n)) n,
    ]..sort((a, b) => a.x.compareTo(b.x));
    expect([for (final n in buttons) n.id], ['close', 'retry']);
    // No text-only diff.
    expect(await env.proposals(), isEmpty);
    // Nothing runs: no spinner.
    expect(await b.js('document.body.dataset.status'), isNot('busy'));
    // The place in the text ends with a glyph (one letter of the field, the
    // next one is the picture under the line), and that glyph does not turn.
    expect(await env.shownText(), contains('$_old2\uFFFC\uFFFC\n'));
    final picture = [
      for (final n in await b.all(label: '#missingImage', role: 'img'))
        if (n.w > 100) n,
    ].last;
    List<Rgb> line(Shot shot) => [
      for (var y = picture.y.floor() - 30; y < picture.y.floor(); y++)
        for (var x = picture.x.floor(); x < picture.x + 300; x++) shot.at(x, y),
    ];
    final before = line(await b.look());
    expect(before.toSet(), hasLength(greaterThan(2)));
    await Future<void>.delayed(const Duration(milliseconds: 170));
    expect(line(await b.look()), before);
    await visibleTextOk(env);
    await shoot(env, 'failed');
    // The text and both images are untouched.
    expect((await env.draft(id))['text'], startsWith('$_guide\n\nKoniec'));

    // The same page fails again: still held, the try counted.
    await b.click('#retry');
    final until = DateTime.now().add(const Duration(seconds: 10));
    while ((await onlyHold())['tries'] != 1 && DateTime.now().isBefore(until)) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect((await onlyHold())['tries'], 1);
    expect(await env.proposals(), isEmpty);

    await b.click('#close');
    await b.wait('!document.body.dataset.held', what: 'hold gone');
    await b.gone('#held-${hold['id']}');
    expect((await held(id))['held'], isEmpty);
    expect(await env.mark('spans'), isEmpty);
  });

  test('one shot failed: it lands marked and the old image of that step '
      'stays', () async {
    final env = card.env;
    final b = env.b;
    card.claude.onRewrite = () =>
        _reply([_shot('a', 'Zapisz'), _shot('b', 'Nic')]);
    final made = await env.server.post('/api/drafts', {'kind': 'text'});
    final id = (made! as Draft)['id']! as String;
    await env.server.post('/api/drafts/$id/brief', {'brief': 'Poradnik [noq]'});
    await env.server.post('/api/drafts/$id', {
      'text': _guide,
      'claude': <Object?>[],
      'to': '',
      'subject': '',
    }, method: 'PUT');
    await b.goto('${env.base}/d/?id=$id');
    await askChange(env, 0, _guide.length, 'popraw');
    await b.wait(
      "JSON.parse(document.body.dataset.hunks ?? '[]').length > 0",
      timeout: 40,
      what: 'partial proposal shown',
    );
    final [shown] = await env.proposals();
    expect(shown['missing'], ['b']);
    final [prop as Draft] =
        (await env.draft(id))['proposals']! as List<Object?>;
    expect(prop['replacement'], contains('![A](assets/a-'));
    expect(prop['replacement'], isNot(contains(_old1)));
    expect(prop['replacement'], contains(_old2));
    expect(prop['missing'], ['b']);
    expect(await b.all(label: '#held-', contains: true), isEmpty);
    await visibleTextOk(env);
    await shoot(env, 'partial');
    // The frames of the old pictures have the same name, but are larger.
    final [glyph] = [
      for (final n in await b.all(label: '#missingImage', role: 'img'))
        if (n.w < 100) n,
    ];
    await b.seen(
      (shot) => shot.painted(_danger, inside: boxOf(glyph)),
      what: 'the glyph of the missing picture',
    );
  });
}
