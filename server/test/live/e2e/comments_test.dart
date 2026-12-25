/// Comments while proposals wait (`tests/e2e/test_comments.py`): one on a
/// waiting proposal revises it in place, one elsewhere keeps both waiting.
///
/// The changes are read from the body mark `hunks`. The toolbar stands above
/// the line it is about, or below it when there is no room above; in both
/// places it must leave the change in that line in view.
@Tags(['live'])
library;

import 'dart:math';

import 'editor.dart';
import 'env.dart';

const _text = 'Hi there.\n\nalpha beta gamma end.\n\nfour five six seven.';

/// The ids of the waiting proposals, as JSON.
const _ids = '''
JSON.stringify(JSON.parse(document.body.dataset.hunks ?? '[]').map(p => p.id))''';

void main() {
  final env = useEnv();

  /// A text draft in the editing phase, opened in the editor; its id.
  Future<String> draft() async {
    final Env(:b, :base, :server) = env();
    final made = await server.post('/api/drafts', {'kind': 'text'});
    final id = (made! as Draft)['id']! as String;
    await server.post('/api/drafts/$id/brief', {'brief': 'A note [noq]'});
    await server.post('/api/drafts/$id', {
      'text': _text,
      'claude': <Object?>[],
    }, method: 'PUT');
    await b.goto('$base/d/?id=$id');
    await env().inEditor();
    expect(await env().written(), _text);
    return id;
  }

  Future<List<String>> ids() async => [
    for (final proposal in await env().proposals()) '${proposal['id']}',
  ];

  Future<void> eachSize(Future<void> Function(int width) look) async {
    final Env(:b) = env();
    for (final (width, height) in const [(1920, 1080), (390, 844)]) {
      await b.viewport(width, height, mobile: width == 390);
      await look(width);
    }
    await b.viewport(1920, 1080);
  }

  /// Opens the change form on [needle] at both sizes: it leaves the change
  /// [hunk], which stands in the same line, in view.
  Future<void> toolbarShots(String needle, String hunk, String name) =>
      eachSize((width) async {
        final Env(:b) = env();
        await env().caret(0);
        final bare = await b.pixels(await b.find('#$hunk'));
        await env().openChange(needle);
        final tools = [
          for (final id in ['#ask', '#rewrite', '#change', '#submit'])
            await b.find(id),
          await b.find(env().label('instruction'), role: 'textbox'),
        ];
        final line = await b.find('#$hunk');
        final top = tools.map((node) => node.y).reduce(min);
        final bottom = tools.map((node) => node.y + node.h).reduce(max);
        expect(
          bottom <= line.y + 1 || top >= line.y + line.h - 1,
          isTrue,
          reason: 'tools $top to $bottom, the line at ${line.y}+${line.h}',
        );
        expect(top, greaterThanOrEqualTo(0));
        expect(tools.every((n) => n.x >= 0 && n.x + n.w <= width), isTrue);
        await b.screenshot('$name-$width');
        // Nothing lies over the change either.
        expect(await b.pixels(line), bare);
      });

  test('a comment on a waiting proposal revises it', () async {
    final Env(:b) = env();
    final id = await draft();
    await env().propose('alpha beta gamma');
    // "alpha 2 gamma better": beta -> 2, and " better".
    await env().hunkCount(2);
    final [old] = await ids();
    await toolbarShots('beta', 'hunk-$old-0', 'toolbar-in-proposal');
    await env().comment('beta', 'shorter');
    await env().idle();
    // Claude revised his own words: "alpha 2 gamma", in place.
    await env().hunkCount(1);
    expect(await ids(), [old]);
    expect(await env().inserts(), ['2']);
    // Nothing is applied yet.
    expect(await env().doc(), _text);
    await b.click('#acceptAll');
    await env().hunkCount(0);
    final after = _text.replaceFirst('alpha beta gamma', 'alpha 2 gamma');
    expect(await env().doc(), after);
    expect((await env().saved(id))['text'], after);
  });

  test('a comment elsewhere keeps both waiting', () async {
    final Env(:b) = env();
    final id = await draft();
    await env().propose('four five');
    await env().comment('six seven', 'longer');
    await env().idle();
    await b.wait('JSON.parse($_ids).length === 2', what: 'two proposals');
    final [first, second] = await ids();
    expect(await b.all(label: '#acceptAll'), hasLength(1));
    await eachSize((width) async {
      await env().caret(0);
      await b.screenshot('two-proposals-$width');
    });

    /// Presses [button] of the first change of [proposal].
    Future<void> decide(String proposal, String button) async {
      final hunk = await b.find('#hunk-$proposal-0');
      final mine = [
        for (final node in await b.all(label: button))
          if (node.x >= hunk.x - 1 &&
              node.x + node.w <= hunk.x + hunk.w + 1 &&
              node.y >= hunk.y - 1 &&
              node.y + node.h <= hunk.y + hunk.h + 1)
            node,
      ];
      expect(mine, hasLength(1), reason: '$button of $proposal');
      await b.clickAt(
        mine.single.x + mine.single.w / 2,
        mine.single.y + mine.single.h / 2,
      );
    }

    await decide(first, '#acceptHunk');
    await b.wait("$_ids === '[$second]'", what: 'the first accepted');
    await decide(second, '#rejectHunk');
    await env().hunkCount(0);
    final after = _text.replaceFirst('four five', 'four five rewritten');
    expect(await env().doc(), after);
    expect(await env().tinted(), contains('rewritten'));
    expect((await env().saved(id))['text'], after);
  });

  test('Enter in the instruction adds a line', () async {
    final Env(:b) = env();
    await draft();
    await env().openChange('four five');
    await b.type('first');
    await b.key('Enter');
    await b.type('second');
    expect(await b.focusedText(), 'first\nsecond');
    expect(await b.js('document.body.dataset.busy ?? null'), isNull);
    // The form is still open; only its button sends.
    await b.find(env().label('instruction'), role: 'textbox');
    await b.click('#submit');
    await env().idle();
    await b.wait('JSON.parse($_ids).length > 0', what: 'diff shown');
  });
}
