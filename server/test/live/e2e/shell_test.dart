/// The shell around the page (app/web/sw.js, app/lib/src/build_watch.dart,
/// app/lib/src/tab_copies.dart) with a server that really dies: the service
/// worker opens the page without it, a new build loads the open page again,
/// and edits nobody saved outlive a crashed tab and a killed browser.
@Tags(['live'])
library;

import 'dart:convert';
import 'dart:io';

import 'copies.dart';
import 'editor.dart';
import 'env.dart';

/// The worker controls the page and has put away what a start needs.
const _warm = '''
navigator.serviceWorker.ready.then(async () => {
  for (const name of await caches.keys()) {
    const cache = await caches.open(name);
    if (await cache.match(location.origin + '/d/'))
      return navigator.serviceWorker.controller !== null;
  }
  return false;
})''';

/// `[[cache name, paths], ...]`.
const _caches = '''
caches.keys().then((names) => Promise.all(names.map(async (name) =>
  [name, (await (await caches.open(name)).keys())
    .map((r) => new URL(r.url).pathname)])))''';

/// The build of the document that is open.
const _build = "document.querySelector('meta[name=build]').content";

/// The page came through the worker, not from the server.
const _byWorker =
    "performance.getEntriesByType('navigation')[0].workerStart > 0";

String _status(String state) => "document.body.dataset.status === '$state'";

bool _runs(File command) {
  try {
    return command.readAsStringSync().isNotEmpty;
  } on FileSystemException {
    return false;
  }
}

Future<String> _draft(Env e, String text) async {
  final made = await e.server.post('/api/drafts', {'kind': 'text'});
  final id = (made! as Draft)['id']! as String;
  await e.server.post('/api/drafts/$id', {
    'text': text,
    'phase': 'editing',
  }, method: 'PUT');
  return id;
}

Future<void> _open(Env e, Tab page, String id) async {
  await page.front();
  await page.goto('${e.base}/d/?id=$id');
  await page.wait(_warm, timeout: 30, what: 'the worker has the page');
}

Future<void> _type(Env e, Tab page, String text) async {
  await page.front();
  await page.focus(e.label('editor'));
  await page.key('End', modifiers: ctrl);
  await page.type(text);
}

Future<void> _shows(Tab page, String text) => page.wait(
  'document.body.dataset.text === ${jsonEncode(text)}',
  what: 'the text "$text"',
);

void main() {
  final env = useEnv();

  /// The server is back, on its first build, whatever the test did.
  void restore() => addTearDown(() async {
    await env().server.stop();
    await env().server.start();
  });

  test('the worker keeps the page and nothing the server says', () async {
    final e = env();
    await _open(e, e.b, await _draft(e, 'kept'));
    final caches = ((await e.b.js(_caches))! as List<Object?>)
        .cast<List<Object?>>();
    expect(caches.single.first, 'ds-e2e');
    final paths = (caches.single.last! as List<Object?>).cast<String>();
    expect(
      paths,
      containsAll([
        '/',
        '/d/',
        '/main.dart.js',
        '/canvaskit/chromium/canvaskit.wasm',
        '/locales/en.json',
        '/locales/pl.json',
      ]),
    );
    final said = [
      for (final path in paths)
        if (path.startsWith('/api/') || path == '/version' || path == '/sw.js')
          path,
    ];
    expect(said, isEmpty);
  });

  test('the page opens and works with the server gone', () async {
    final e = env();
    final id = await _draft(e, 'alpha beta');
    await _open(e, e.b, id);
    restore();
    await e.server.stop();
    await e.b.reload();
    expect(await e.b.js(_byWorker), isTrue);
    await _shows(e.b, 'alpha beta');
    await _type(e, e.b, ' gamma');
    await e.b.wait(_status('error'), what: 'not saved');
    // The list was never open in this browser; the worker has it all the same.
    await e.b.goto('${e.base}/');
    expect(await e.b.js(_byWorker), isTrue);
    await e.b.goto('${e.base}/d/?id=$id');
    await _shows(e.b, 'alpha beta gamma');
    await e.server.start();
    await e.b.wait(_status('saved'), timeout: 20, what: 'saved again');
    expect((await e.draft(id))['text'], 'alpha beta gamma');
  });

  test('a new build loads the open page again, its edits stay', () async {
    final e = env();
    final id = await _draft(e, 'build');
    await _open(e, e.b, id);
    expect(await e.b.js(_build), 'e2e');
    restore();
    await e.server.stop();
    await _type(e, e.b, ' test');
    await e.b.wait(_status('error'), what: 'not saved');
    await e.b.js('window.__oldPage = true');
    await e.server.start(build: 'e3');
    await e.b.ready();
    expect(await e.b.js(_build), 'e3');
    await _shows(e.b, 'build test');
    await e.b.wait(
      '$_caches.then((c) => c.length === 1 && c[0][0] === "ds-e3")',
      timeout: 30,
      what: 'only the cache of the new build',
    );
    await e.b.wait(_status('saved'), timeout: 20, what: 'saved');
    expect((await e.draft(id))['text'], 'build test');
    // One new build is one reload: the page then stays as it is.
    await e.b.js('window.__stays = true');
    await Future<void>.delayed(const Duration(seconds: 7));
    expect(await e.b.js('window.__stays'), isTrue);
  });

  test('a crashed tab leaves its edits to the next one', () async {
    final e = env();
    final id = await _draft(e, 'one');
    final tab = await e.browser.newTab();
    await _open(e, tab, id);
    restore();
    await e.server.stop();
    await _type(e, tab, ' two');
    await tab.wait(keeps('one two'), what: 'the copy');
    // The process of the page dies, and the service worker in it. Not by
    // `Page.crash`: the core dump froze the process for over 10 s, so the next
    // tab waited for that worker (measured 25 Dec).
    final renderer = await e.browser.rendererOf(tab);
    expect(Process.killPid(renderer, ProcessSignal.sigkill), isTrue);
    // A process that ended has no command line any more.
    final command = File('/proc/$renderer/cmdline');
    for (var i = 0; i < 100 && _runs(command); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(_runs(command), isFalse);
    await e.browser.closeTab(tab);
    await e.b.front();
    await e.b.goto('${e.base}/d/?id=$id');
    await _shows(e.b, 'one two');
    await e.server.start();
    await e.b.wait(_status('saved'), timeout: 20, what: 'saved');
    expect((await e.draft(id))['text'], 'one two');
  });

  test('a killed browser brings the edits back at its next start', () async {
    final e = env();
    final id = await _draft(e, 'one');
    final profile = Directory.systemTemp.createTempSync('ds-shell-profile-');
    addTearDown(() => profile.deleteSync(recursive: true));
    final first = await Browser.start(profile: profile.path);
    await _open(e, first.page, id);
    restore();
    await e.server.stop();
    await _type(e, first.page, ' two');
    await first.page.wait(keeps('one two'), what: 'the copy');
    await first.close();
    final next = await Browser.start(profile: profile.path);
    addTearDown(next.close);
    await next.page.goto('${e.base}/d/?id=$id');
    await _shows(next.page, 'one two');
    await e.server.start();
    await next.page.wait(_status('saved'), timeout: 20, what: 'saved');
    expect((await e.draft(id))['text'], 'one two');
  });
}
