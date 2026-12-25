/// `tests/e2e/test_multitab_proposals.py`: proposals, held answers and
/// permission cards live on the server, so both tabs on a draft show the same
/// ones, a release lands once, and a real server restart changes nothing for
/// either tab. A Flutter tab draws only while it is in front, so a tab is read
/// right after it is brought there.
@Tags(['live'])
library;

import 'dart:convert';
import 'dart:io';

import '../capture/support.dart' show Site;
import 'cardenv.dart';

/// What one tab shows: the text, every change of every proposal and the ids of
/// the permission cards.
typedef Look = ({String doc, String proposals, List<String> cards});

Future<void> _front(Tab page) async {
  await page.front();
  await page.js(
    'new Promise(r => requestAnimationFrame(() => requestAnimationFrame( '
    '() => setTimeout(r, 0))))',
  );
}

Future<Look> _look(Tab page) async {
  await _front(page);
  final cards = {
    for (final n in await page.all(label: '#held-', contains: true)) n.id,
  }.toList()..sort();
  return (
    doc: (await page.js('document.body.dataset.text ?? ""'))! as String,
    proposals:
        (await page.js('document.body.dataset.hunks ?? "[]"'))! as String,
    cards: cards,
  );
}

int _hunks(Look look) => [
  for (final p in jsonDecode(look.proposals) as List<Object?>)
    ((p! as Draft)['hunks']! as List<Object?>).length,
].fold(0, (sum, n) => sum + n);

/// Both tabs show one and the same text, proposals and permission cards.
Future<Look> _sameView(
  Env e,
  Tab other, {
  required bool hunks,
  required int cards,
  int seconds = 15,
}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (true) {
    final a = await _look(e.b);
    final b = await _look(other);
    if (a.doc == b.doc &&
        a.proposals == b.proposals &&
        a.cards.join() == b.cards.join() &&
        (_hunks(a) > 0) == hunks &&
        a.cards.length == cards) {
      return a;
    }
    if (DateTime.now().isAfter(end)) fail('tabs differ: $a / $b');
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

Future<String> _draft(Env e, String text) async {
  final made = await e.server.post('/api/drafts', {'kind': 'text'});
  final id = (made! as Draft)['id']! as String;
  await e.server.post('/api/drafts/$id/brief', {'brief': 'Poradnik [noq]'});
  await _put(e, id, text);
  return id;
}

Future<void> _put(Env e, String id, String text) => e.server.post(
  '/api/drafts/$id',
  {'text': text, 'claude': <Object?>[], 'to': '', 'subject': ''},
  method: 'PUT',
);

Future<void> _open(Env e, Tab page, String id) async {
  await page.front();
  await page.goto('${e.base}/d/?id=$id');
  await page.wait("document.body.dataset.ready === '1'", what: 'editor ready');
}

Future<void> _openBoth(Env e, Tab other, String id) async {
  await _open(e, e.b, id);
  await _open(e, other, id);
}

/// Tab A selects [needle] of [text] and asks Claude for a change (a rewrite
/// without an [instruction]); returns once A is idle again.
Future<void> _ask(
  Env e,
  String text,
  String needle, [
  String instruction = '',
]) async {
  await _front(e.b);
  final start = text.indexOf(needle);
  if (instruction.isEmpty) {
    await e.selectText(needle);
    await e.b.click('#rewrite');
  } else {
    await askChange(e, start, start + needle.length, instruction);
  }
  await e.idle();
}

/// The text under each held span, as the tab marks it.
const _heldMarks =
    "JSON.parse(document.body.dataset.spans ?? '[]')"
    ' .map(([, f, t]) => document.body.dataset.text.slice(f, t))';

Future<void> _marks(Tab page, String text, String what) async {
  await _front(page);
  await page.wait(
    'JSON.stringify($_heldMarks) === ${jsonEncode(jsonEncode([text]))}',
    what: what,
  );
}

Future<void> _holds(Env e) => e.b.wait(
  "document.body.dataset.held === '1'",
  timeout: 40,
  what: 'A holds the answer',
);

/// The one request held on draft [id].
Future<Draft> _request(Env e, String id) async {
  final listing = (await e.server.get('/api/drafts/$id/held'))! as Draft;
  final [hold as Draft] = listing['held']! as List<Object?>;
  final [request as Draft] = hold['requests']! as List<Object?>;
  return request;
}

/// The card's picture is painted in [other]; then allow it there.
Future<void> _allowIn(Env e, Tab other, String id) async {
  final shot = (await _request(e, id))['shot']! as String;
  await _front(other);
  await shotShown(e, shot, page: other);
  await other.click('#allowRest');
  await other.click('#sendGrant');
}

void main() {
  final env = useEnv();
  late Site site;
  late Tab other;
  setUpAll(() async {
    site = await Site.start();
    other = await env().browser.newTab();
  });
  tearDownAll(() async => await site.close());

  String guide() => 'Otworzyć ${site.base}/index.html i kliknąć „Zapisz”.';

  test('a proposal asked in A shows in B; accepting there updates A', () async {
    final e = env();
    const text = 'Warm and short greetings.\n\nSecond line stays.';
    final id = await _draft(e, text);
    await _openBoth(e, other, id);
    await _ask(e, text, 'Warm and short');
    final seen = await _sameView(e, other, hunks: true, cards: 0);
    // Nothing applied by asking.
    expect(seen.doc, startsWith('Warm and short greetings.'));
    await _front(other);
    await other.click('#acceptAll');
    final after = await _sameView(e, other, hunks: false, cards: 0);
    expect(after.doc, isNot(seen.doc));
    final saved = await e.draft(id);
    expect(saved['text'], after.doc);
    expect(saved['proposals'], isEmpty);
    expect(
      saved['claude'],
      isNotEmpty,
      reason: "the accepted text carries Claude's tint",
    );
  });

  test('a card shows in both tabs and one answer clears both', () async {
    final e = env();
    final text = guide();
    final full = '$text\n\nKoniec.';
    final id = await _draft(e, full);
    await _openBoth(e, other, id);
    final sent = site.count('POST /api/save');
    await _ask(e, full, text, '[shot]');
    await _holds(e);
    await _sameView(e, other, hunks: false, cards: 1);
    await _front(other);
    await other.wait(
      "document.body.dataset.held === '1'",
      what: 'B busy like A',
    );
    expect(site.count('POST /api/save'), sent);
    await _allowIn(e, other, id);
    final done = await _sameView(e, other, hunks: true, cards: 0, seconds: 40);
    expect(site.count('POST /api/save'), sent + 1);
    // Released once: one proposal on the server, one change in each tab (the
    // two tabs show the same, so this is both).
    expect((await e.draft(id))['proposals'], hasLength(1));
    expect(_hunks(done), 1);
    expect(done.proposals, contains('(assets/shot-1-'));
  });

  test('a server restart changes nothing for either tab', () async {
    final e = env();
    final text = guide();
    final full = 'Warm greetings today.\n\n$text\n\nKoniec.';
    final id = await _draft(e, full);
    await _openBoth(e, other, id);
    await _ask(e, full, 'Warm greetings');
    await _ask(e, full, text, '[shot]');
    await _holds(e);
    final before = await _sameView(e, other, hunks: true, cards: 1);
    final serverBefore = await e.draft(id);
    await e.server.stop(ProcessSignal.sigterm);
    await e.server.start();
    final after = await _sameView(e, other, hunks: true, cards: 1, seconds: 30);
    expect(after.doc, before.doc);
    expect(after.proposals, before.proposals);
    expect(after.cards, before.cards);
    expect((await e.draft(id))['proposals'], serverBefore['proposals']);
    // The restarted server still honours the card: granting it in B lands the
    // answer in both tabs.
    await _allowIn(e, other, id);
    final done = await _sameView(e, other, hunks: true, cards: 0, seconds: 40);
    expect(_hunks(done), greaterThan(_hunks(before)));
  });

  test('a held span follows edits in a tab that did not ask', () async {
    final e = env();
    final text = guide();
    final full = 'Head line.\n\n$text\n\nKoniec.';
    final id = await _draft(e, full);
    await _openBoth(e, other, id);
    await _ask(e, full, text, '[shot]');
    await _holds(e);
    await _marks(other, text, 'B marks the span');
    // Text lands before the span: B drew the ask-time range, which then covers
    // other text.
    await _put(e, id, 'New first line.\n\n$full');
    await _sameView(e, other, hunks: false, cards: 1);
    await _marks(other, text, 'B follows the span');
    // A reloaded tab asked nothing: it reads the server's span.
    await _open(e, other, id);
    await _marks(other, text, 'reloaded B marks the span');
    await _marks(e.b, text, 'A marks the span');
  });
}
