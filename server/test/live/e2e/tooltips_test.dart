/// `tests/e2e/test_tooltips.py`: tooltips on icon-only buttons.
@Tags(['live'])
library;

import 'editor.dart';
import 'env.dart';
import 'tips.dart';

void main() {
  final env = useEnv();

  test('hover, focus, demos and locale on the desktop', () async {
    final e = env();
    final b = e.b;
    final did = await e.tipDraft();
    await b.viewport(1920, 1080);
    await b.goto('${e.base}/');
    await b.find('#delete');
    await b.mouse('mouseMoved', 900, 600);
    final before = await b.names();
    for (final key in ['newMail', 'newText', 'uiLocale', 'delete']) {
      await b.hover('#$key');
      final v = await b.bubble(tip(key));
      expect(inside(v) && !v.demo, isTrue, reason: '$key $v');
      // The bubble is hidden from screen readers.
      expect(await b.names(), before, reason: key);
    }
    await b.mouse('mouseMoved', 900, 600);
    await b.noBubble();
    await b.hover('#newMail');
    await b.bubble(tip('newMail'));
    await b.key('Escape');
    await b.noBubble();

    // Every icon-only button on the page has a tip.
    for (final node in await b.all(role: 'button')) {
      // A list row is not an icon: it shows its own words.
      if (node.id.isEmpty || node.id.startsWith('open-')) continue;
      await b.mouse('mouseMoved', 900, 600);
      await b.noBubble();
      await b.mouse('mouseMoved', node.x + node.w / 2, node.y + node.h / 2);
      final seen = await b.bubble(null, 3).onError((e, _) {
        fail('no tip on ${node.id} ${node.name} $node: $e');
      });
      expect(seen.label, node.id);
    }

    // The keyboard focus shows the bubble; Tab moves it on.
    await b.mouse('mouseMoved', 900, 600);
    await b.goto('${e.base}/');
    await b.find('#delete');
    const focused =
        'window.__e2e.focused()?.closest("[flt-semantics-identifier]")'
        '?.getAttribute("flt-semantics-identifier")';
    for (var i = 0; i < 6; i++) {
      await b.key('Tab');
      await b.js('new Promise(r => setTimeout(r, 150))');
      if (await b.js(focused) == 'newMail') break;
    }
    await b.wait('$focused === "newMail"', what: 'focus newMail');
    await b.bubble(tip('newMail'));
    await b.key('Tab');
    await b.bubble(tip('newText'));
    await b.js('window.__e2e.focused().blur()');
    await b.noBubble();

    await b.goto('${e.base}/d/?id=$did');
    await e.textShown();
    for (final key in ['back', 'gmail']) {
      await b.hover('#$key');
      final v = await b.bubble(tip(key));
      expect(!v.demo && inside(v), isTrue, reason: '$key $v');
    }

    // The selection toolbar's demos.
    for (final key in ['ask', 'rewrite', 'change']) {
      await b.mouse('mouseMoved', 900, 900);
      await toolbarOn(e, 'alpha beta');
      await b.hover('#$key');
      final v = await b.bubble(tip(key));
      // The text is the word alone: the sample never holds the draft.
      expect(v.demo && v.text == tip(key), isTrue, reason: '$key $v');
      expect(await b.moving(v), isTrue, reason: key);
      if (key == 'ask') await b.screenshot('tip-hover-ask-1920');
    }

    // Accept and reject show demos; clicking still acts at once.
    await b.mouse('mouseMoved', 900, 900);
    await proposeSample(e);
    for (final key in ['acceptHunk', 'rejectHunk']) {
      await b.hover('#$key');
      final v = await b.bubble(tip(key));
      expect(v.demo, isTrue);
      expect(await b.moving(v), isTrue, reason: key);
    }
    final hunks = (await e.inserts()).length;
    await b.click('#acceptHunk');
    await e.hunkCount(hunks - 1);
    await b.hover('#rejectAll');
    await b.bubble(tip('rejectAll'));
    await b.click('#rejectAll');
    await e.hunkCount(0);

    // The history panel: restore and close show above the dialog.
    await b.click('#history');
    await b.hover('#restore');
    expect(inside(await b.bubble(tip('restore'))), isTrue);
    await b.hover('#close');
    await b.bubble(tip('close'));
    await b.click('#close');

    // Reduced motion: the text and one still end frame.
    await b.call('Emulation.setEmulatedMedia', {
      'features': [
        {'name': 'prefers-reduced-motion', 'value': 'reduce'},
      ],
    });
    for (final key in ['ask', 'change']) {
      await b.mouse('mouseMoved', 900, 900);
      await toolbarOn(e, 'alpha beta');
      await b.hover('#$key');
      final v = await b.bubble(tip(key));
      expect(v.demo, isTrue);
      expect(await b.moving(v), isFalse, reason: key);
      await b.screenshot('tip-still-$key-1920');
    }
    await b.call('Emulation.setEmulatedMedia', {'features': <Object?>[]});

    // Polish tips; the control's name stays the full label.
    await b.mouse('mouseMoved', 900, 900);
    await b.click('#uiLocale');
    await b.wait("document.documentElement.lang === 'pl'", what: 'pl');
    await b.bubble(tip('uiLocale', 'pl'));
    await b.hover('#undo');
    await b.bubble(tip('undo', 'pl'));
    expect(
      (await b.find('#undo')).name,
      (words('pl')['labels']! as Map<String, Object?>)['undo'],
    );
    await b.click('#uiLocale');
    await b.wait("document.documentElement.lang === 'en'", what: 'en');
  }, timeout: const Timeout(Duration(minutes: 3)));

  // Python also forced `dir=rtl` on the document. The painted page takes its
  // direction from its locale (en, pl), so there is no such page to test.
  for (final (width, height) in [(390, 844), (1920, 1080)]) {
    test('the bubble stays in a $width px window', () async {
      final e = env();
      final b = e.b;
      final did = await e.tipDraft();
      await b.viewport(width, height);
      for (final url in ['/', '/d/?id=$did']) {
        await b.goto('${e.base}$url');
        await b.find(url == '/' ? '#delete' : '#back');
        if (url != '/') await e.textShown();
        // The tools: the controls in the bottom 80 px.
        final tools = [
          for (final node in await b.all(role: 'button'))
            if (node.id.isNotEmpty && node.y + node.h > height - 80) node,
        ];
        expect(tools, isNotEmpty, reason: url);
        for (final node in tools) {
          await b.mouse('mouseMoved', 0, 0);
          await b.noBubble();
          await b.mouse('mouseMoved', node.x + node.w / 2, node.y + node.h / 2);
          if (node.disabled) continue;
          final v = await b.bubble().onError((e, _) {
            fail('$url $node: $e');
          });
          expect(inside(v), isTrue, reason: '$url ${node.id} $v');
        }
      }
    }, timeout: const Timeout(Duration(minutes: 2)));
  }
}
