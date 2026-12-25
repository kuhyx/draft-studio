/// The list and editor pages at every target size, both directions: nothing
/// overflows sideways, every control is on screen and uncovered
/// (`tests/e2e/test_viewports.py`).
@Tags(['live'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'editor.dart';
import 'env.dart';

const _sizes = [
  (3840, 2160),
  (2560, 1440),
  (1920, 1080),
  (1366, 768),
  (390, 844),
];

/// The problems of the page: every button and field (the draft's text, `#to`,
/// `#subject`) and the ask card.
const _check = '''
(() => {
  const out = [];
  if (document.documentElement.scrollWidth > innerWidth + 1) {
    out.push('overflow-x ' + document.documentElement.scrollWidth);
  }
  const all = window.__e2e.all().filter(e => {
    const r = e.getBoundingClientRect();
    return r.width > 0 && r.height > 0;
  });
  const text = all.map(e => window.__e2e.name(e) + ' ' + (e.value ?? ''))
    .join(' ');
  for (const bad of ['[object Object]', 'undefined', 'NaN']) {
    if (text.includes(bad)) out.push('bad text ' + bad);
  }
  for (const el of all) {
    const role = window.__e2e.role(el);
    const card = window.__e2e.name(el).includes('[en] About');
    if (role !== 'button' && role !== 'textbox' && !card) continue;
    const r = el.getBoundingClientRect();
    const name = el.getAttribute('flt-semantics-identifier') ||
      window.__e2e.name(el);
    if (r.bottom > innerHeight || r.right > innerWidth || r.top < 0 ||
        r.left < 0) {
      out.push('off screen ' + name);
      continue;
    }
    if (card) continue;
    const hit = el.getRootNode().elementFromPoint(
      r.left + r.width / 2, r.top + r.height / 2);
    if (!hit || !(hit === el || el.contains(hit))) out.push('covered ' + name);
  }
  return out;
})()
''';

void main() {
  final env = useEnv();
  late String id;

  setUpAll(() async {
    final server = env().server;
    final mail = await server.post('/api/drafts', {'kind': 'mail'});
    id = (mail! as Draft)['id']! as String;
    await server.post('/api/drafts/$id/brief', {
      'brief': 'A long mail to the owner about the website [noq]',
    });
    final text =
        'Dear owner,\n\n'
        '${'This is a long paragraph of the draft that wraps across '
                'lines. ' * 12}';
    await server.post('/api/drafts/$id', {
      'text': text,
      'claude': [
        [0, 40],
      ],
      'to': 'owner@example.com',
      'subject': 'About the website',
    }, method: 'PUT');
    await server.post('/api/drafts/$id/ask', {
      'text': text,
      'from': 0,
      'to': 10,
      'question': 'Too formal?',
    });
    await server.post('/api/drafts', {'kind': 'text'});
    // The other direction is a language file of its own.
    final rtl = jsonDecode(
      File(p.join(server.locales, 'en.json')).readAsStringSync(),
    ) as Draft;
    rtl['dir'] = 'rtl';
    File(p.join(server.locales, 'xx.json')).writeAsStringSync(jsonEncode(rtl));
  });

  for (final (width, height) in _sizes) {
    for (final rtl in [false, true]) {
      test('${width}x$height rtl=$rtl', () async {
        final browser = await Browser.start(width: width, height: height);
        try {
          final b = browser.page;
          final base = env().base;
          if (rtl) {
            await b.goto('$base/');
            await b.click('#uiLocale'); // en -> pl
            await b.find('#newMail', role: 'button');
            await b.wait(
              "window.__e2e.find('New mail draft', null, false).length === 0",
              what: 'pl',
            );
            await b.click('#uiLocale'); // pl -> xx
            await b.find('New mail draft');
          }
          for (final (name, url) in [('list', '/'), ('editor', '/d/?id=$id')]) {
            await b.goto('$base$url');
            if (name == 'list') {
              await b.find('#open-', contains: true);
            } else {
              await b.find('[en] About', contains: true);
              await b.find(env().label('editor'), role: 'textbox');
            }
            expect(
              await b.js('document.documentElement.dir'),
              rtl ? 'rtl' : 'ltr',
              reason: '$name direction',
            );
            final problems = await b.js(_check);
            await b.screenshot('vp-$name-${width}x$height${rtl ? '-rtl' : ''}');
            expect(problems, isEmpty, reason: name);
          }
          expect(browser.errors, isEmpty);
        } finally {
          await browser.close();
        }
      });
    }
  }
}
