/// Flow 2: proposals and diffs, stale drop, autosave, undo and history, mail
/// fields, Claude's failure (`tests/e2e/test_flow_edit.py`).
@Tags(['live'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'editor.dart';
import 'env.dart';
import 'tips.dart';

/// The page holds the text [text].
String _shows(String text) =>
    'document.body.dataset.text === ${jsonEncode(text)}';

/// Keeps what the page tells a screen reader by itself.
const _listen = '''
(() => {
  window.__said = [];
  new MutationObserver(changes => {
    for (const change of changes) {
      if (change.target.closest?.('flt-announcement-host')) {
        window.__said.push(change.target.textContent);
      }
    }
  }).observe(document.documentElement, {childList: true, subtree: true});
})()''';

void main() {
  final env = useEnv();

  /// The texts the server has kept of the open draft, by version.
  Future<Map<int, String>> versions() async {
    final id = await env().draftId();
    final history =
        (await env().server.get('/api/drafts/$id/history'))! as Draft;
    return {
      for (final entry in history['versions']! as List<Object?>)
        if (entry case {'v': final int v, 'text': final String text}) v: text,
    };
  }

  /// A bit of the ground of a field, right of its words.
  Future<String> ground(String label) async {
    final at = await env().b.find(label, role: 'textbox');
    return await env().b.pixels((
      name: at.name,
      role: at.role,
      value: at.value,
      id: at.id,
      x: at.x + at.w - 60,
      y: at.y + 12,
      w: 40,
      h: at.h - 24,
      disabled: at.disabled,
      checked: at.checked,
    ));
  }

  /// A mail draft as the intake flow leaves it, with one plain edit of his.
  setUpAll(() async {
    await env().newDraft('mail', 'Mail to the venue owner [2rounds]', [
      ['Anna Nowak', 'Warm and short'],
      ['Friday'],
    ]);
    await env().written();
    await env().caret('Draft for Mail'.length);
    await env().b.type(' (MINE)');
    await env().saved(await env().draftId());
  });

  test('c10 c11 a diff per hunk', () async {
    final b = env().b;
    await env().caret((await env().doc()).length);
    await b.type('\nalpha beta gamma delta');
    await env().saved(await env().draftId());
    final before = await env().doc();
    expect(before, endsWith('\nalpha beta gamma delta'));
    await env().propose('alpha beta gamma');
    await env().hunkCount(2);
    final hunk = ((await env().proposals()).single['hunks']! as List).first;
    final [from as int, to as int, _] = hunk as List<Object?>;
    expect(before.substring(from, to), 'beta');
    expect(await env().doc(), before); // nothing applied yet
    await b.screenshot('c10-diff');
    await b.click('#acceptHunk');
    await env().hunkCount(1);
    await b.click('#rejectHunk');
    await env().hunkCount(0);
    expect(
      await env().doc(),
      before.replaceFirst('alpha beta gamma', 'alpha 2 gamma'),
    );
    // Accept all of one proposal.
    await env().propose('alpha 2 gamma delta');
    await b.click('#acceptAll');
    await env().hunkCount(0);
    expect(await env().doc(), endsWith('alpha 2 gamma delta better'));
    // Reject all of another.
    final snapshot = await env().doc();
    await env().propose('gamma delta better');
    await b.click('#rejectAll');
    await env().hunkCount(0);
    expect(await env().doc(), snapshot);
  });

  test('c12 c14 your text is replaced only on accept', () async {
    final b = env().b;
    await env().caret((await env().doc()).length);
    await b.type('\nmy zork words here');
    await env().saved(await env().draftId());
    expect(await env().tinted(), isNot(contains('zork')));
    await env().propose('my zork words');
    expect(await env().doc(), contains('my zork words here')); // still his
    expect(await env().tinted(), isNot(contains('zork')));
    await b.click('#acceptAll');
    await env().hunkCount(0);
    expect(await env().doc(), endsWith('my 2 words better here'));
    final tinted = await env().tinted();
    expect(tinted, allOf(contains('2'), contains('better')));
    // The text beside it stays his.
    expect(tinted.split('|').last, isNot(contains('here')));
    // Words of Claude written anew beside his: his stay plain and unchanged.
    await env().propose('Draft for Mail', 'shout');
    await b.click('#acceptAll');
    await env().hunkCount(0);
    expect(await env().doc(), contains('(MINE)'));
    expect(await env().tinted(), isNot(contains('MINE')));
    await b.screenshot('c12-accepted');
  });

  test('c13 a stale proposal is dropped', () async {
    await env().propose('Warm and short');
    final start = (await env().doc()).indexOf('Warm and short');
    await env().caret((await env().shownText()).indexOf('Warm') + 4);
    await env().b.type('ly');
    await env().hunkCount(0);
    final text = await env().doc();
    expect(text, contains('Warmly and short'));
    expect(text.substring(start, start + 20), isNot(contains('2')));
  });

  test('c16 it saves by itself, and opens again', () async {
    final Env(:b, :base, :server) = env();
    await env().caret(0);
    await b.type('Hi! ');
    final id = await env().draftId();
    await b.goto('$base/'); // leaves right away
    await Future<void>.delayed(const Duration(milliseconds: 600));
    await b.goto('$base/d/?id=$id');
    await b.wait(
      "document.body.dataset.text?.startsWith('Hi! ')",
      what: 'reopened text',
    );
    final file = File(p.join(server.data, 'drafts', id, 'draft.md'));
    expect(file.readAsStringSync(), startsWith('Hi! '));
  });

  test('c17 undo walks the history, and restore', () async {
    final b = env().b;
    final id = await env().draftId();
    for (final word in [' one', ' two']) {
      await env().caret((await env().doc()).length);
      await b.type(word);
      await env().saved(id);
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    final withTwo = await env().doc();
    expect(withTwo, endsWith(' one two'));
    await b.click('#undo');
    await b.wait('!(${_shows(withTwo)})', what: 'undone');
    // Back over the reload, through the saved versions.
    final seen = [await env().doc()];
    for (var i = 0; i < 6; i++) {
      await b.click('#undo');
      await Future<void>.delayed(const Duration(milliseconds: 400));
      await env().idle();
      seen.add(await env().doc());
    }
    // Every step went to an older saved text, never forward.
    expect(seen.toSet().length, greaterThanOrEqualTo(4), reason: '$seen');
    expect((await versions()).values, contains(seen.last));
    expect(seen.last, isNot(withTwo));
    expect(seen.last, isNot(endsWith(' one two')));
    // Restore the newest version, then undo the restore.
    await b.click('#history');
    await b.find('#restore', role: 'button');
    await b.screenshot('c17-history');
    final current = await env().doc();
    final saved = await versions();
    final newestFirst = saved.keys.toList()..sort((a, b) => b - a);
    await b.click(
      '#restore',
      nth: newestFirst.indexWhere((v) => saved[v] == withTwo),
    );
    await b.wait(_shows(withTwo), what: 'restored');
    await b.gone('#restore');
    await b.click('#undo');
    await b.wait(_shows(current), what: 'undo restore');
    await b.click('#redo');
    await b.wait(_shows(withTwo), what: 'redo restore');
    await env().saved(id);
  });

  test('c27 the mail fields are yours', () async {
    final b = env().b;
    final id = await env().draftId();
    // The ground of a field says who wrote it.
    expect(await ground('#subject'), isNot(await ground('#to')));
    await b.click('#to', role: 'textbox');
    await b.type('owner@example.com');
    await b.fill('#subject', 'My subject');
    await b.wait("document.body.dataset.status !== 'saved'", what: 'unsaved');
    final meta = (await env().saved(id))['meta']! as Draft;
    expect(meta, containsPair('to', 'owner@example.com'));
    expect(meta, containsPair('subject', 'My subject'));
    expect(meta, containsPair('subjectAuthor', 'you'));
    expect(meta, containsPair('toAuthor', 'you'));
    expect(await ground('#subject'), await ground('#to'));
  });

  test("c23 Claude's failure leaves the text alone", () async {
    final b = env().b;
    final before = await env().doc();
    await b.js(_listen);
    await env().selectText('Friday');
    await b.click('#change');
    await b.wait(
      "window.__e2e.focused()?.getAttribute('aria-label') === "
      '${jsonEncode(env().label('instruction'))}',
      what: 'instruction focus',
    );
    await b.type('[fail]');
    await b.click('#submit');
    final status = await b.find('#status-error-', contains: true, timeout: 15);
    expect(status.name, startsWith('Claude could not'));
    // An icon alone was missed (2026-12-18): the sentence pops in the bubble,
    // and the place shows an alert.
    final bubble = await b.bubble();
    expect(bubble.label, 'error');
    expect(bubble.text, startsWith('Claude could not'));
    expect(await b.js('document.body.dataset.signal'), 'failed');
    // `role=alert`: a screen reader says it without being asked.
    await b.wait(
      "window.__said.some(s => s.startsWith('Claude could not'))",
      what: 'the alert said',
    );
    expect(await env().doc(), before);
    await b.screenshot('c23-error');
  });
}
