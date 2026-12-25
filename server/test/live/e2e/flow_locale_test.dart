/// Flow 3 (`tests/e2e/test_flow_locale.py`).
@Tags(['live'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'editor.dart';
import 'env.dart';

void main() {
  final env = useEnv();

  test('c20 a Polish brief and a language switch', () async {
    final Env(:b, :base) = env();
    await b.goto('$base/');
    await b.click('#newText');
    await env().inEditor();
    await b.fill(env().label('brief'), 'Napisz krótki tekst o wiośnie [noq]');
    await b.click('#sendBrief');
    await env().written();
    expect(await b.fieldText('#lang'), 'pl');
    // The text field's own language, for the spelling and the screen reader.
    await env().focusText();
    await b.wait(
      "window.__e2e.focused()?.closest('[lang]')?.getAttribute('lang') "
      "=== 'pl'",
      what: 'the field is Polish',
    );
    await env().selectText('Napisz');
    await b.click('#ask');
    await b.wait(
      "window.__e2e.focused()?.tagName === 'TEXTAREA' && "
      "window.__e2e.focused().getAttribute('aria-label') !== "
      '${jsonEncode(env().label('editor'))}',
      what: 'instruction focus',
    );
    await b.type('Dlaczego?');
    await b.click('#submit');
    await env().idle();
    await b.find('[pl]', contains: true);
    await env().propose('Napisz', 'lang');
    expect((await env().inserts()).first, startsWith('[pl]'));
    await b.click('#rejectAll');
    await env().hunkCount(0);
    await b.fill('#lang', 'en');
    await env().saved(await env().draftId());
    await env().propose('Napisz', 'lang');
    expect((await env().inserts()).first, startsWith('[en]'));
    await b.click('#rejectAll');
    await env().hunkCount(0);
  });

  test('c21 c22 locale switch, a dropped-in file and rtl', () async {
    final Env(:b, :server) = env();
    Future<void> named(String name) => b.wait(
      "window.__e2e.name(window.__e2e.find('#undo', null, false)[0] ?? "
      'document.body) === ${jsonEncode(name)}',
      what: 'undo is $name',
    );
    const root = 'document.documentElement';
    await b.click('#uiLocale'); // en -> pl
    await named('Cofnij');
    await b.wait("$root.lang === 'pl'", what: 'html lang pl');
    // Drop in a new language file: it loads with no rebuild, and its dir=rtl
    // mirrors the layout.
    final xx = jsonDecode(
      File(p.join(server.locales, 'en.json')).readAsStringSync(),
    ) as Draft;
    xx['dir'] = 'rtl';
    (xx['labels']! as Draft)['undo'] = 'XX-undo';
    File(p.join(server.locales, 'xx.json')).writeAsStringSync(jsonEncode(xx));
    await b.click('#uiLocale'); // pl -> xx
    await named('XX-undo');
    await b.wait("$root.dir === 'rtl'", what: 'rtl');
    final back = await b.find('#back');
    final undo = await b.find('#undo');
    expect(back.x, greaterThan(undo.x), reason: 'back icon now on the right');
    expect(await b.js('$root.scrollWidth <= innerWidth'), isTrue);
    await b.screenshot('c22-rtl');
    await b.click('#uiLocale'); // back to en (en < pl < xx)
    await named('Undo');
    await b.wait("$root.dir === 'ltr'", what: 'ltr');
  });

  test('c18 delete moves the draft to trash', () async {
    final Env(:b, :base, :server) = env();
    // The two drafts of the cases above are in the list too.
    final before =
        ((await server.get('/api/drafts'))! as Draft)['drafts']! as List;
    for (final kind in ['mail', 'text', 'text'].skip(before.length)) {
      await server.post('/api/drafts', {'kind': kind});
    }
    await b.goto('$base/');
    const rows = "window.__e2e.find('#open-', null, true)";
    await b.wait('$rows.length === 3');
    final row = await b.find('#open-', contains: true);
    final victim = row.id.substring('open-'.length);
    // The trash button lying on that row, whatever the order in the tree.
    final trash = (await b.all(label: '#delete'))
        .singleWhere((n) => n.y >= row.y && n.y + n.h <= row.y + row.h);
    await b.clickAt(trash.x + trash.w / 2, trash.y + trash.h / 2);
    await b.wait('$rows.length === 2');
    expect(await b.all(label: '#open-$victim'), isEmpty);
    final trashed = Directory(p.join(server.data, 'trash'))
        .listSync()
        .where((e) => p.basename(e.path).startsWith(victim))
        .toList();
    expect(trashed, isNotEmpty);
    expect(File(p.join(trashed.first.path, 'draft.md')).existsSync(), isTrue);
    await b.screenshot('c18-list');
  });
}
