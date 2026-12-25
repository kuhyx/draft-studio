/// Images in the editor (`tests/e2e/test_images.py`): paste and drop upload,
/// the picture shows under its line, a broken reference shows an icon.
///
/// A picture is paint, so it is found by its one colour in a screenshot, and
/// the lines of the text by their ink.
@Tags(['live'])
library;

import 'dart:io';

import 'package:path/path.dart' as p;

import '../../support/imgdata.dart';
import 'editor.dart';
import 'env.dart';
import 'paint.dart';

const _blue = (30, 120, 200);
const _red = (220, 40, 40);

GivenFile _picture(String name, int width, int height, Rgb color) => (
  name: name,
  type: 'image/png',
  bytes: png(width: width, height: height, rgb: [color.$1, color.$2, color.$3]),
);

void main() {
  final env = useEnv();

  Future<String> openDraft(String text) async {
    final Env(:b, :base, :server) = env();
    final made = await server.post('/api/drafts', {'kind': 'text'});
    final id = (made! as Draft)['id']! as String;
    await server.post('/api/drafts/$id', {
      'text': text,
      'phase': 'editing',
    }, method: 'PUT');
    await b.goto('$base/d/?id=$id');
    await env().written();
    return id;
  }

  Future<Box> field() async => boxOf(await env().textShown());

  test('paste and drop upload and render', () async {
    final Env(:b, :base, :server) = env();
    const text = 'Intro line\nSecond line';
    final id = await openDraft(text);
    await env().caret(text.length);
    await b.paste([_picture('wide shot.png', 2400, 120, _blue)]);
    await b.wait(
      "document.body.dataset.text.includes('](assets/')",
      what: 'markdown inserted',
    );
    var doc = await env().doc();
    final name = doc.split('](assets/')[1].split(')')[0];
    expect(name, allOf(startsWith('wide-shot-'), endsWith('.png')));
    expect(doc, '$text\n![](assets/$name)\n');
    var area = await field();
    final (shot, wide) = await b.seen((shot) {
      final found = shot.painted(_blue, inside: area)?.box;
      return found == null ? null : (shot, found);
    }, what: 'the pasted picture');
    await b.screenshot('img-paste');
    // Under its line: the two lines and the one that names it are above. The
    // edge of a scaled picture is one soft row of pixels more.
    final above = shot.lines((
      x: area.x,
      y: area.y,
      w: area.w,
      h: wide.y - 1 - area.y,
    ));
    expect(above, hasLength(3));
    // The whole picture, scaled down to the width of the text.
    expect(wide.w, allOf(greaterThan(area.w / 2), lessThanOrEqualTo(area.w)));
    expect(wide.w / wide.h, closeTo(2400 / 120, 1));
    // It is the uploaded file in its full size.
    final path = '/api/drafts/$id/assets/$name';
    expect(b.requests, contains('$base$path'));
    expect(
      await b.js(
        "fetch('$path').then(r => r.blob()).then(createImageBitmap) "
        '.then(i => i.width)',
      ),
      2400,
    );

    // Drop a second picture onto the start of the first line.
    final first = shot.lines(area).first;
    await b.drop(
      [_picture('dot.png', 40, 30, _red)],
      // The left edge of the text; the letter itself starts a little later.
      wide.x,
      first.y + first.h / 2,
    );
    await b.wait(
      "document.body.dataset.text.split('](assets/').length === 3",
      what: 'drop inserted',
    );
    doc = await env().doc();
    expect(doc.split('\n').first, startsWith('![](assets/dot-'));
    area = await field();
    final (after, dot) = await b.seen((shot) {
      final found = shot.painted(_red, inside: area)?.box;
      return found == null ? null : (shot, found);
    }, what: 'the dropped picture');
    // Its own size, give or take the soft edge.
    expect(dot.w, closeTo(40, 1));
    expect(dot.h, closeTo(30, 1));
    expect(
      after.lines((x: area.x, y: area.y, w: area.w, h: dot.y - 1 - area.y)),
      hasLength(1),
    );

    await env().idle();
    final state = await env().saved(id);
    expect(state['text'], await env().doc());
    final stored = [
      for (final file in Directory(
        p.join(server.data, 'drafts', id, 'assets'),
      ).listSync())
        p.basename(file.path),
    ];
    expect(stored, hasLength(2));
    expect(stored, contains(name));
  });

  test('a broken reference shows an icon', () async {
    final Env(:b) = env();
    await openDraft('![lost](assets/missing-0.png)\nafter');
    final broken = await b.find('#missingImage', role: 'img');
    // Named by the label alone: no text stands in for the picture.
    expect(broken.name, env().label('missingImage'));
    expect(broken.name, isNotEmpty);
    // The icon stands in the middle, in the colour of the frame.
    final shot = await b.look();
    final frame = shot.at(
      broken.x.round() + 1,
      (broken.y + broken.h / 2).round(),
    );
    final icon = shot.painted(
      frame,
      inside: (
        x: broken.x + broken.w / 2 - 20,
        y: broken.y + broken.h / 2 - 20,
        w: 40,
        h: 40,
      ),
    );
    expect(icon?.count, greaterThan(50));
  });
}
