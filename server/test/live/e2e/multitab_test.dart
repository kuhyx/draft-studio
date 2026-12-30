/// `tests/e2e/test_multitab.py`: one draft open in several places shows the
/// same text. Tabs of one browser share one event stream; a second browser is
/// a second place with its own. The text is the body mark `data-text`, the
/// state of the last save `data-status`.
@Tags(['live'])
library;

import 'dart:convert';

import 'editor.dart';
import 'env.dart';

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
}

Future<void> _caretAt(Env e, Tab page, int at) async {
  // Input goes to the front tab of a headless browser.
  await page.front();
  await page.focus(e.label('editor'));
  await page.select(at, at);
}

Future<void> _typeAt(Env e, Tab page, int at, String text) async {
  await _caretAt(e, page, at);
  await page.type(text);
}

Future<String> _shows(
  Tab page,
  List<String> needles, {
  double timeout = 5,
}) async {
  final cond = [
    for (final needle in needles)
      '(document.body.dataset.text ?? "").includes(${jsonEncode(needle)})',
  ].join(' && ');
  await page.wait(cond, timeout: timeout, what: 'tab shows $needles');
  return (await page.js('document.body.dataset.text'))! as String;
}

Future<void> _savedOn(Tab page, String what, [String state = 'saved']) =>
    page.wait("document.body.dataset.status === '$state'", what: what);

Future<Object?> _text(Env e, String id) async => (await e.draft(id))['text'];

Future<void> _network(Tab page, {required bool offline}) async {
  await page.call('Network.emulateNetworkConditions', {
    'offline': offline,
    'latency': 0,
    'downloadThroughput': -1,
    'uploadThroughput': -1,
  });
}

void main() {
  final env = useEnv();

  /// A second tab for one test; its errors fail the test.
  Future<Tab> tab() async {
    final made = await env().browser.newTab();
    addTearDown(() async {
      expect(made.errors, isEmpty);
      await env().browser.closeTab(made);
      await env().b.front();
    });
    return made;
  }

  test('typing in one tab shows in the other', () async {
    final e = env();
    final other = await tab();
    final id = await _draft(e, 'Dear Ann,\n\nsee you soon.');
    await _open(e, e.b, id);
    await _open(e, other, id);
    await _typeAt(e, e.b, 'Dear Ann,'.length, ' hello');
    final watch = Stopwatch()..start();
    expect(
      await _shows(other, ['Dear Ann, hello']),
      'Dear Ann, hello\n\nsee you soon.',
    );
    // The editor waits 400 ms before it saves; the other tab follows within
    // about a second.
    expect(watch.elapsed, lessThan(const Duration(milliseconds: 2500)));
  });

  test('edits made at once in two tabs both survive', () async {
    final e = env();
    final other = await tab();
    final id = await _draft(e, 'one two three');
    await _open(e, e.b, id);
    await _open(e, other, id);
    // Both type before either autosave fires: one save is stale and rebases.
    // The carets are set first, so that no text arrives in between. The other
    // tab goes out of sight before it draws the last step of its caret.
    await _caretAt(e, other, 'one two three'.length);
    await _typeAt(e, e.b, 0, 'AAA ');
    await other.front();
    await other.type(' BBB');
    const want = 'AAA one two three BBB';
    expect(await _shows(e.b, ['AAA', 'BBB']), want);
    expect(await _shows(other, ['AAA', 'BBB']), want);
    await _savedOn(e.b, 'A saved');
    await _savedOn(other, 'B saved');
    expect(await _text(e, id), want);
  });

  test('words from another tab leave a cursor that just moved', () async {
    final e = env();
    final other = await tab();
    final id = await _draft(e, 'one two three');
    await _open(e, e.b, id);
    await _open(e, other, id);
    // The tab keeps the focus, so no blur tells of its cursor.
    await other.call('Emulation.setFocusEmulationEnabled', {'enabled': true});
    await _caretAt(e, other, 0);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    // A busy browser: its own word of the moved cursor comes too late.
    await other.js(
      "window.addEventListener('selectionchange', "
      '(e) => { if (e.isTrusted) e.stopImmediatePropagation(); }, true)',
    );
    await _caretAt(e, other, 'one two three'.length);
    await _typeAt(e, e.b, 0, 'AAA ');
    await _shows(other, ['AAA']);
    await other.front();
    await other.type(' BBB');
    const want = 'AAA one two three BBB';
    expect(await _shows(other, ['AAA', 'BBB']), want);
    await _savedOn(other, 'B saved');
    expect(await _text(e, id), want);
  });

  test('seven tabs of one browser all follow', () async {
    // Seven event streams would take all six HTTP/1.1 connections Chrome
    // allows: one tab holds the stream.
    final e = env();
    final id = await _draft(e, 'start');
    final tabs = [for (var i = 0; i < 6; i++) await tab()];
    await _open(e, e.b, id);
    for (final t in tabs) {
      await _open(e, t, id);
    }
    await _typeAt(e, tabs.last, 'start'.length, ' from seven');
    for (final page in [e.b, ...tabs]) {
      expect(await _shows(page, ['start from seven']), 'start from seven');
    }
    await _savedOn(tabs.last, 'saved');
    expect(await _text(e, id), 'start from seven');
  });

  test('an offline tab keeps its edit and merges when back', () async {
    final e = env();
    final id = await _draft(e, 'middle');
    final other = await Browser.start();
    addTearDown(other.close);
    final away = other.page;
    await _open(e, e.b, id);
    await _open(e, away, id);
    await _network(away, offline: true);
    await _typeAt(e, away, 0, 'OFF ');
    await _savedOn(away, 'save failed offline', 'error');
    await _typeAt(e, e.b, 'middle'.length, ' ON');
    await _savedOn(e.b, 'online tab saved');
    await _network(away, offline: false);
    expect(await _shows(away, ['OFF', 'ON'], timeout: 10), 'OFF middle ON');
    expect(await _shows(e.b, ['OFF', 'ON'], timeout: 10), 'OFF middle ON');
    expect(await _text(e, id), 'OFF middle ON');
  });

  test('a tab keeps unsent answers and focus when saves echo', () async {
    final e = env();
    final made = await e.server.post('/api/drafts', {'kind': 'mail'});
    final id = (made! as Draft)['id']! as String;
    await e.server.post('/api/drafts/$id', {
      'intake': [
        {'q': 'Who?', 'a': null, 'round': 0},
      ],
      'phase': 'intake',
    }, method: 'PUT');
    await _open(e, e.b, id);
    await e.b.click('#answer-0', role: 'textbox');
    await e.b.type('my answer');
    await e.b.click('#to', role: 'textbox');
    await e.b.type('ann@example.com');
    await e.b.wait(
      "fetch('/api/drafts/$id').then(r => r.json()) "
      ".then(s => s.meta.to === 'ann@example.com')",
      what: 'to saved',
    );
    // The save's own echo and the stream's open have come back by now.
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    expect(
      await e.b.js(
        'window.__e2e.focused()?.closest("[flt-semantics-identifier]")'
        '?.getAttribute("flt-semantics-identifier")',
      ),
      'to',
    );
    // A field says what it holds only with the focus.
    expect(await e.b.fieldText('#answer-0'), 'my answer');
  });

  test('an edit elsewhere drops a pending proposal with the cross', () async {
    final e = env();
    final other = await tab();
    final id = await _draft(e, 'Warm and short greetings.');
    await _open(e, e.b, id);
    await _open(e, other, id);
    await e.b.front();
    await e.propose('Warm and short');
    await _typeAt(e, other, 2, 'X');
    await e.b.front();
    await e.b.wait(
      "document.body.dataset.signal === 'gone'",
      what: 'cross pulse',
    );
    await e.hunkCount(0);
    expect(await _shows(e.b, ['WaXrm']), 'WaXrm and short greetings.');
  });

  test('the stream passes on when its holder leaves', () async {
    final e = env();
    final other = await tab();
    final id = await _draft(e, 'lead');
    // The first opener holds the lock and the stream.
    await _open(e, e.b, id);
    await _open(e, other, id);
    await e.b.front();
    await e.b.goto('${e.base}/');
    await e.server.post('/api/drafts/$id', {
      'text': 'lead changed',
    }, method: 'PUT');
    expect(await _shows(other, ['lead changed']), 'lead changed');
  });
}
