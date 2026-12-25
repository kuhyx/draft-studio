/// `tests/e2e/test_tooltips_touch.py`: a long press names, a tap acts.
@Tags(['live'])
library;

import 'editor.dart';
import 'env.dart';
import 'tips.dart';

const _held = Duration(milliseconds: 800);

void main() {
  final env = useEnv();

  test('long press shows the bubble without acting, a tap acts', () async {
    final e = env();
    final b = e.b;
    final did = await e.tipDraft();
    await b.viewport(390, 844, mobile: true);
    await b.goto('${e.base}/d/?id=$did');
    await e.textShown();
    final before = await e.doc();

    // Long press on rewrite: the bubble above, while held; no action.
    await toolbarOn(e, 'alpha beta');
    final button = await b.find('#rewrite');
    Bubble? shown;
    await b.touch(
      '#rewrite',
      hold: _held,
      during: () async {
        await b.bubble(tip('rewrite'));
        // Let the demo reach its end frame.
        await Future<void>.delayed(const Duration(milliseconds: 1800));
        await b.screenshot('tip-longpress-rewrite-390');
        shown = await b.bubble(tip('rewrite'));
      },
    );
    final v = shown!;
    expect(v.b <= button.y && inside(v) && v.demo, isTrue, reason: '$v');
    await b.noBubble();
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(await b.js('!document.body.dataset.busy'), isTrue);
    expect(await e.doc(), before);
    expect(await e.proposals(), isEmpty);

    // A quick tap acts at once and leaves no bubble.
    await b.touch('#ask');
    await b.find(e.label('instruction'), role: 'textbox', timeout: 3);
    await b.noBubble();

    // A long press at the top edge: never under the finger.
    final undo = await b.find('#undo');
    Bubble? top;
    await b.touch(
      '#undo',
      hold: _held,
      during: () async => top = await b.bubble(tip('undo')),
    );
    final u = top!;
    expect(inside(u), isTrue, reason: '$u');
    expect(
      u.b <= undo.y || u.l >= undo.x + undo.w || u.r <= undo.x,
      isTrue,
      reason: '$u $undo',
    );

    // A long press on accept does not accept.
    await e.caret(0);
    await proposeSample(e, tap: true);
    final hunks = (await e.inserts()).length;
    await b.touch(
      '#acceptHunk',
      hold: _held,
      during: () => b.bubble(tip('acceptHunk')),
    );
    await b.noBubble();
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect((await e.inserts()).length, hunks);
    await b.touch('#acceptHunk');
    await e.hunkCount(hunks - 1);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
