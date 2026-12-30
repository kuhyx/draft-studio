/// No fake images (`tests/e2e/test_missing_assets.py`): the made-up image link
/// of Claude is cut from its proposal (the span pulses); a typed one shows a
/// red frame. kuhy: "fake images are worse than no image at all".
///
/// Pulse and frame are paint: they are found by their colour in a screenshot.
@Tags(['live'])
library;

import 'package:draft_studio_server/src/claude_fake.dart' show fakeImage;

import 'editor.dart';
import 'env.dart';
import 'paint.dart';

const _text = 'Alpha beta gamma delta';

/// `warning` and `danger` of the design system's palette.
const _warning = (0xE0, 0xA6, 0x3C);
const _danger = (0xE2, 0x58, 0x5F);

void main() {
  final env = useEnv();

  Future<String> openDraft([String text = _text]) async {
    final Env(:b, :base, :server) = env();
    final made = await server.post('/api/drafts', {'kind': 'mail'});
    final id = (made! as Draft)['id']! as String;
    await server.post('/api/drafts/$id/brief', {
      'brief': 'Mail to the owner [noq]',
    });
    await server.post('/api/drafts/$id', {
      'text': text,
      'claude': <Object?>[],
      'to': 'a@b.c',
      'subject': 'Hi',
    }, method: 'PUT');
    await b.goto('$base/d/?id=$id');
    expect(await env().written(), text);
    return id;
  }

  test('an invented image is dropped', () async {
    final Env(:b, :server) = env();
    final id = await openDraft();
    final field = boxOf(await env().textShown());
    final before = await b.look();
    final words = before.words(before.lines(field).first);
    expect(words, hasLength(4));
    // Claude answers with text plus a link to an image nobody uploaded: the
    // proposal keeps the text, the link is cut, and the span pulses.
    await env().propose('beta gamma', '[fakeimg]');
    // The ring is there at once, the glyph fades in: the pulse is both.
    final glyphFrom = words[2].x + words[2].w + 10;
    final pulse = await b.seen((shot) {
      final seen = shot.painted(_warning, inside: field);
      if (seen == null) return null;
      return seen.box.x + seen.box.w > glyphFrom ? seen : null;
    }, what: 'the pulse with its glyph');
    expect(await b.js('document.body.dataset.signal'), 'stripped');
    expect(await b.js('document.body.dataset.status'), 'saved');
    await b.screenshot('stripped-signal-1920');
    // The ring is around "beta gamma"; the glyph follows on the same line.
    expect(pulse.box.x, inExclusiveRange(words[0].x + words[0].w, words[1].x));
    expect(pulse.box.x + pulse.box.w, greaterThan(glyphFrom));
    expect(pulse.box.y, greaterThanOrEqualTo(0));
    expect(pulse.box.y + pulse.box.h, lessThanOrEqualTo(1080));
    expect(await env().inserts(), [' rewritten']);
    expect(await env().doc(), _text);
    final history =
        (await server.get('/api/drafts/$id/history'))! as Map<String, Object?>;
    final logged = [
      for (final version in history['versions']! as List<Object?>)
        if (version case {'type': 'proposal'} && final Map<String, Object?> v)
          v,
    ];
    expect(logged.single['stripped'], ['![](assets/$fakeImage)']);
    await b.wait('!document.body.dataset.signal', what: 'pulse over');
    expect((await b.look()).painted(_warning, inside: field), isNull);
    await b.click('#acceptAll');
    await env().hunkCount(0);
    expect(
      await env().doc(),
      _text.replaceFirst('beta gamma', 'beta gamma rewritten'),
    );
  });

  test('a typed one is framed and not approved', () async {
    final Env(:b, :server) = env();
    final id = await openDraft();
    // kuhy types the same link himself: saved as typed, drawn as a red dashed
    // frame, no picture.
    const link = '\n![](assets/$fakeImage)';
    await env().caret(_text.length);
    await b.type(link);
    final frame = await b.find('#missingImage', role: 'img');
    expect(frame.name, 'Missing');
    expect(frame.w, greaterThan(100));
    expect(frame.h, greaterThan(50));
    expect(frame.y, greaterThanOrEqualTo(0));
    expect(frame.y + frame.h, lessThanOrEqualTo(1080));
    final shot = await b.seen(
      (shot) =>
          shot.painted(_danger, inside: boxOf(frame)) == null ? null : shot,
      what: 'the red frame',
    );
    await b.screenshot('missing-image-frame');
    // Its upper edge is dashed: red and not red by turns, all along.
    final row = [
      for (var x = frame.x.ceil() + 6; x < frame.x + frame.w - 6; x++)
        shot.painted(
              _danger,
              inside: (x: x.toDouble(), y: frame.y, w: 1, h: 3),
            ) !=
            null,
    ];
    final turns = [
      for (var i = 1; i < row.length; i++)
        if (row[i] != row[i - 1]) i,
    ];
    expect(turns.length, greaterThan(20));
    // Nothing but the glyph and its tint is inside: no picture.
    final inner = (
      x: frame.x + 6,
      y: frame.y + 6,
      w: frame.w - 12,
      h: frame.h - 12,
    );
    final glyph = shot.painted(_danger, inside: inner)!.box;
    expect(glyph.w, inInclusiveRange(20, 40));
    expect(glyph.h, inInclusiveRange(20, 40));
    expect(glyph.x + glyph.w / 2, closeTo(frame.x + frame.w / 2, 3));
    expect(shot.lines(inner), hasLength(1));
    expect((await env().saved(id))['text'], '$_text$link');

    // Approve is refused while the image is missing: the button stays off, so
    // Gmail and PDF stay off.
    await b.click('#approve');
    await b.find('#status-error-missing-asset');
    expect((await b.find('#approve')).checked, isFalse);
    final meta = (await env().draft(id))['meta']! as Draft;
    expect(meta['phase'], 'editing');
    await expectLater(
      server.post('/api/drafts/$id/approve', {'text': '$_text$link'}),
      throwsA(
        isA<Refused>()
            .having((e) => e.status, 'status', 409)
            .having((e) => e.body, 'body', contains('"missing-asset"')),
      ),
    );
  });
}
