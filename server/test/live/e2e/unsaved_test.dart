/// Unsaved edits outlive the page (`tests/e2e/test_unsaved.py`): the browser
/// keeps them, a reopened draft goes on with them.
///
/// Most cases kill the server for real: the service worker serves the page
/// from its cache, and the edits save once the server is back. Two make the
/// answers of the page's own saves vanish instead (`dsHold`: a save reaches
/// the server, its answer never the page, `dsGot` is its status; `dsMute`: the
/// page cannot ask for the draft, so it never hears of another writer).
///
/// The copies are in IndexedDB (app/lib/src/tab_copies.dart). A living tab
/// keeps its copy after a save, so "no record" of the Python page is "no copy
/// that differs from the server's draft in it" here.
@Tags(['live'])
library;

import 'dart:convert';

import 'copies.dart';
import 'editor.dart';
import 'env.dart';

const _net = '''
(() => {
  const real = window.fetch.bind(window);
  window.fetch = (input, init) => {
    const url = String(input instanceof Request ? input.url : input);
    const method = ((init && init.method) || 'GET').toUpperCase();
    const s = sessionStorage;
    if (s.dsMute && (url.includes('/api/open') ||
        (method === 'GET' && url.includes('/api/drafts/')))) {
      return Promise.reject(new TypeError('Failed to fetch'));
    }
    if (s.dsHold && url.endsWith('/save')) {
      s.dsSent = new TextDecoder().decode(init.body);
      void real(input, init)
        .then((r) => { s.dsGot = String(r.status); }, () => undefined);
      return new Promise(() => undefined);
    }
    return real(input, init);
  };
})();
''';

/// The unsaved copies: `{text, to, subject}`.
const _records =
    '''
$allCopies.then((all) => all.map((r) => r.copy)
  .filter(c => !c.server || c.text !== c.server.text ||
    c.to !== (c.server.meta?.to ?? '') ||
    c.subject !== (c.server.meta?.subject ?? '')))''';

const _warm = '''
navigator.serviceWorker.ready.then(async () => {
  for (const k of await caches.keys()) {
    if (await (await caches.open(k)).match(location.origin + '/d/')) {
      return navigator.serviceWorker.controller !== null;
    }
  }
  return false;
})''';

const _caches = '''
caches.keys().then(async (ks) => {
  const out = [];
  for (const k of ks) {
    out.push([k, (await (await caches.open(k)).keys())
      .map((r) => new URL(r.url).pathname)]);
  }
  return out;
})''';

const _saved = "document.body.dataset.status === 'saved'";

void main() {
  final env = useEnv();

  /// The test may kill the server; it is back at the end whatever happens.
  void backAtEnd() => addTearDown(() async {
    await env().server.stop();
    await env().server.start();
  });

  Future<void> cutNet() async {
    final Env(:b) = env();
    final made = await b.call('Page.addScriptToEvaluateOnNewDocument', {
      'source': _net,
    });
    addTearDown(() async {
      await b.js('try { sessionStorage.clear() } catch {}');
      await b.call('Page.removeScriptToEvaluateOnNewDocument', {
        'identifier': made['identifier'],
      });
    });
  }

  Future<String> draft(String text, [String kind = 'text']) async {
    final server = env().server;
    final made = await server.post('/api/drafts', {'kind': kind});
    final id = (made! as Draft)['id']! as String;
    await server.post('/api/drafts/$id', {
      'text': text,
      'phase': 'editing',
    }, method: 'PUT');
    return id;
  }

  Future<void> open(Tab page, String id) async {
    await page.front();
    await page.goto('${env().base}/d/?id=$id');
    await page.wait(_warm, timeout: 30, what: 'page kept by the worker');
  }

  Future<void> typeAt(Tab page, int at, String text) async {
    await page.front();
    await page.focus(env().label('editor'));
    await page.select(at, at);
    await page.type(text);
  }

  Future<void> records(Tab page, String cond) =>
      page.wait('$_records.then((r) => $cond)', what: 'copies where $cond');

  Future<Object?> stored(String id) async => (await env().draft(id))['text'];

  /// Closes the page the way a closed tab does: the lock goes with it.
  Future<void> leave(Tab page) async {
    await page.js('sessionStorage.clear()');
    await page.call('Page.navigate', {'url': 'about:blank'});
    await page.wait("location.href === 'about:blank'", what: 'left the page');
  }

  test('edits typed with the server dead survive a reload', () async {
    backAtEnd();
    final Env(:b, :base, :server) = env();
    final id = await draft('alpha beta', 'mail');
    await open(b, id);
    await server.stop();
    await typeAt(b, 'alpha beta'.length, ' ONE');
    await b.click('#to', role: 'textbox');
    await b.type('ann@example.com');
    await b.click('#subject', role: 'textbox');
    await b.type('Hello');
    await b.wait(
      "document.body.dataset.status === 'error'",
      what: 'save failed',
    );
    await records(
      b,
      "r.some((x) => x.text === 'alpha beta ONE' && "
      "x.to === 'ann@example.com' && x.subject === 'Hello')",
    );
    // A reload with nothing answering.
    await b.goto('$base/d/?id=$id');
    expect(await env().written(), 'alpha beta ONE');
    expect(await b.fieldText('#to'), 'ann@example.com');
    expect(await b.fieldText('#subject'), 'Hello');
    // Still offline, after the reload.
    await typeAt(b, 0, 'NEW ');
    await server.start();
    await b.wait(_saved, timeout: 15, what: 'saved once the server is back');
    final state = await env().draft(id);
    final meta = state['meta']! as Draft;
    expect(
      (state['text'], meta['to'], meta['subject']),
      ('NEW alpha beta ONE', 'ann@example.com', 'Hello'),
    );
    await records(b, 'r.length === 0');
    await leave(b);
  });

  test('every gone tab is replayed, none stays behind', () async {
    backAtEnd();
    final Env(:b, :base, :browser, :server) = env();
    const text = 'one two three';
    final id = await draft(text);
    await open(b, id);
    final other = await browser.newTab();
    await open(other, id);
    await server.stop();
    await typeAt(b, 0, 'AAA ');
    await records(b, 'r.length === 1');
    await typeAt(other, text.length, ' ZZZ');
    await records(b, 'r.length === 2');
    expect(other.errors, isEmpty);
    await browser.closeTab(other);
    await b.front();
    await leave(b);
    await b.goto('$base/d/?id=$id');
    expect(await env().written(), 'AAA one two three ZZZ');
    await server.start();
    await b.wait(_saved, timeout: 15, what: 'both saved');
    expect(await stored(id), 'AAA one two three ZZZ');
    await records(b, 'r.length === 0');
    await leave(b);
  });

  test('edits made while a stale save is in flight survive', () async {
    await cutNet();
    final Env(:b, :server) = env();
    const text = 'one two three';
    final id = await draft(text);
    await open(b, id);
    await b.js("sessionStorage.dsMute = '1'; sessionStorage.dsHold = '1'");
    // Another writer first.
    await server.post('/api/drafts/$id', {'text': 'BBB $text'}, method: 'PUT');
    await typeAt(b, text.length, ' X');
    await b.wait(
      'sessionStorage.dsSent?.includes(${jsonEncode('$text X')})',
      what: 'the save on its way',
    );
    // Typed while the answer is on its way back.
    await typeAt(b, '$text X'.length, 'Y');
    await records(b, "r.some((x) => x.text.includes('$text XY'))");
    // The server refused the stale save, and keeps what it had.
    await b.wait("sessionStorage.dsGot === '409'", what: 'the save refused');
    expect(await stored(id), 'BBB $text');
    await leave(b);
    await open(b, id);
    expect(await env().written(), 'BBB one two three XY');
    await b.wait(_saved, timeout: 15, what: 'saved');
    expect(await stored(id), 'BBB one two three XY');
    await records(b, 'r.length === 0');
    await leave(b);
  });

  test('a save that landed is not replayed twice', () async {
    await cutNet();
    final Env(:b) = env();
    const text = 'one two three';
    final id = await draft(text);
    await open(b, id);
    await b.js("sessionStorage.dsHold = '1'");
    await typeAt(b, text.length, ' X');
    await b.wait(
      "fetch('/api/drafts/$id').then(r => r.json()) "
      ".then(s => s.text.endsWith(' X'))",
      what: 'X landed',
    );
    // It is the page's own save, and its answer never came back.
    await b.wait("sessionStorage.dsGot === '200'", what: 'the save taken');
    expect(
      await b.js('sessionStorage.dsSent.includes(${jsonEncode('$text X')})'),
      isTrue,
    );
    await typeAt(b, '$text X'.length, 'Y');
    await records(b, "r.some((x) => x.text.includes('$text XY'))");
    await leave(b);
    await open(b, id);
    await b.wait(_saved, timeout: 15, what: 'saved');
    expect(await stored(id), 'one two three XY');
    expect(await env().doc(), 'one two three XY');
    await leave(b);
  });

  test('the worker keeps no api answer and follows a new build', () async {
    backAtEnd();
    final Env(:b, :server) = env();
    final id = await draft('build test');
    await open(b, id);
    final [Object? kept] = (await b.js(_caches))! as List<Object?>;
    final [name, Object? paths] = kept! as List<Object?>;
    expect(name, 'ds-e2e');
    expect(paths, containsAll(<String>['/d/', '/']));
    expect(paths, isNot(contains(startsWith('/api/'))));
    expect(paths, isNot(contains('/version')));
    await server.stop();
    // A deploy: the open page learns of it, saves, and reloads.
    await server.start(build: 'e3');
    await b.wait(
      "document.querySelector('meta[name=build]')?.content === 'e3'",
      timeout: 20,
      what: 'page on the new build',
    );
    await b.wait(
      "($_caches).then((c) => c.length === 1 && c[0][0] === 'ds-e3')",
      timeout: 20,
      what: 'old cache gone',
    );
    await leave(b);
  });
}
