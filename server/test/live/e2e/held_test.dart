/// `tests/e2e/test_held.py`: a capture that would POST holds the proposal
/// (busy, nothing sent); a grant through the API releases it, and the page
/// lands it with the real screenshot.
@Tags(['live'])
library;

import 'dart:convert';

import '../capture/support.dart' show Site;
import 'cardenv.dart';

/// POST .../grant: it runs the real capture again.
Future<Object?> grant(Env env, String rid) =>
    env.server.post('/api/captures/$rid/grant', <String, Object?>{});

Future<List<Object?>> heldList(Env env, String id, String key) async {
  final got = (await env.server.get('/api/drafts/$id/held'))! as Draft;
  return got[key]! as List<Object?>;
}

/// The id of the first request of the only held answer.
Future<Draft> onlyRequest(Env env, String id) async {
  final [hold] = await heldList(env, id, 'held');
  final [request] = (hold! as Draft)['requests']! as List<Object?>;
  return request! as Draft;
}

/// The page's picture of asset [name]: it is drawn and loaded at full size.
Future<void> pictureShown(Env env, String id, String name) async {
  await env.b.wait(
    "window.__e2e.find(null, 'img', false).length > 0",
    what: 'screenshot rendered',
  );
  expect(await env.b.all(label: '#missingImage'), isEmpty);
  final url = '/api/drafts/$id/assets/$name';
  expect(env.b.requests, contains('${env.base}$url'));
  final natural = await env.b.js(
    'fetch(${jsonEncode(url)}).then(r => r.blob()) '
    '.then(createImageBitmap).then(i => i.width)',
  );
  expect(natural, 2560);
}

/// No change feed on this page: the release must not reach it before kuhy's
/// field edit.
const noFeed = 'window.EventSource = class { constructor() {} }';

const hide =
    "Object.defineProperty(document, 'visibilityState', "
    "{get: () => 'hidden', configurable: true})";
const show =
    'delete document.visibilityState; '
    "document.dispatchEvent(new Event('visibilitychange'))";

void main() {
  final env = useEnv();
  late Site site;
  setUpAll(() async => site = await Site.start());
  tearDownAll(() async => await site.close());

  test('a held proposal is busy until granted, then lands with its '
      'screenshot', () async {
    final e = env();
    final b = e.b;
    final text = 'Otworzyć ${site.base}/index.html i kliknąć „Zapisz”.';
    final made = await e.server.post('/api/drafts', {'kind': 'text'});
    final id = (made! as Draft)['id']! as String;
    await e.server.post('/api/drafts/$id/brief', {'brief': 'Poradnik [noq]'});
    final doc = '$text\n\nKoniec.';
    await e.server.post('/api/drafts/$id', {
      'text': doc,
      'claude': <Object?>[],
      'to': '',
      'subject': '',
    }, method: 'PUT');
    await b.goto('${e.base}/d/?id=$id');
    final sent = site.count('POST /api/save');

    await askChange(e, 0, text.length, '[shot]');
    await b.wait(
      "document.body.dataset.held === '1'",
      timeout: 40,
      what: 'proposal held',
    );
    await e.idle();
    await b.wait("document.body.dataset.status === 'busy'", what: 'busy');
    expect(await e.proposals(), isEmpty);
    // Held: the capture sent nothing.
    expect(site.count('POST /api/save'), sent);
    // Typing outside the span while held: autosave runs, the spinner stays.
    // The spinner is a letter of the field, not of the draft.
    await e.caret((await e.shownText()).length);
    await b.type('!');
    await b.wait(
      "fetch('/api/drafts/$id').then(r => r.json()) "
      ".then(s => s.text.endsWith('Koniec.!'))",
      what: 'typed text saved',
    );
    expect(await b.js('document.body.dataset.status'), 'busy');
    await b.screenshot('held-busy');

    final request = await onlyRequest(e, id);
    expect(
      (request['reason'], request['detail']),
      ('request', 'POST ${site.base}/api/save'),
    );
    expect(await grant(e, request['id']! as String), contains('md'));
    expect(site.count('POST /api/save'), sent + 1);
    // Coming back to the page polls at once instead of waiting out the backoff.
    await b.js("window.dispatchEvent(new Event('focus'))");
    await b.wait(
      "JSON.parse(document.body.dataset.hunks ?? '[]').length > 0",
      what: 'released proposal shown',
    );
    await b.wait('!document.body.dataset.held', what: 'hold cleared');
    await b.wait(
      "document.body.dataset.status !== 'busy'",
      what: 'spinner gone',
    );
    expect((await e.inserts()).join('|'), contains('(assets/shot-1-'));
    await b.wait(
      "fetch('/api/drafts/$id/held').then(r => r.json()) "
      '.then(l => l.released.length === 0)',
      what: 'release collected',
    );
    await b.screenshot('held-released');
    await b.click('#acceptAll');
    await b.wait(
      "(document.body.dataset.text ?? '').includes('(assets/')",
      what: 'accepted through the server',
    );
    final name = (await e.doc()).split('(assets/')[1].split(')').first;
    await pictureShown(e, id, name);
    await e.saved(id);
    await b.screenshot('held-accepted');
  });

  test('a held first draft survives a field edit saved after its '
      'release', () async {
    final e = env();
    final b = e.b;
    final script = await b.call('Page.addScriptToEvaluateOnNewDocument', {
      'source': noFeed,
    });
    addTearDown(
      () => b.call('Page.removeScriptToEvaluateOnNewDocument', {
        'identifier': script['identifier'],
      }),
    );
    await b.goto('${e.base}/');
    await b.click('#newMail');
    await e.inEditor();
    final id = await e.draftId();
    await b.fill(
      e.label('brief'),
      '[noq] [shot] Otworzyć ${site.base}/index.html i kliknąć „Zapisz”.',
    );
    await b.click('#sendBrief');
    await b.wait(
      "document.body.dataset.held === '1'",
      timeout: 40,
      what: 'first draft held',
    );
    await b.gone(e.label('editor'), role: 'textbox');

    // Hidden page: no poll, so the release waits while kuhy edits the subject
    // after it.
    await b.js(hide);
    final request = await onlyRequest(e, id);
    expect(await grant(e, request['id']! as String), contains('md'));
    final released = await e.draft(id);
    expect((released['meta']! as Draft)['phase'], 'editing');
    expect(released['text'], contains('(assets/shot-1-'));
    await b.click('#subject', role: 'textbox');
    await b.type('Moj temat');
    await b.wait(
      "fetch('/api/drafts/$id').then(r => r.json()) "
      ".then(s => s.meta.subject === 'Moj temat')",
      what: 'subject saved',
    );
    await b.js(show);
    await e.textShown();
    await b.wait('!document.body.dataset.held', what: 'hold cleared');
    expect(await e.written(), contains('(assets/shot-1-'));
    await b.click('#subject', role: 'textbox');
    await b.key('End');
    await b.type('!');
    final state = await e.saved(id);
    expect(state['text'], released['text']);
    expect((state['meta']! as Draft)['subject'], 'Moj temat!');
  });
}
