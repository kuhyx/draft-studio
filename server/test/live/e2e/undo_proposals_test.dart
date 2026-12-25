/// Undo brings back proposals that a slip dropped (kuhy 2026-12-19: select all
/// and Backspace, or reject all) (`tests/e2e/test_undo_proposals.py`).
@Tags(['live'])
library;

import 'dart:convert';

import 'editor.dart';
import 'env.dart';

const _text = 'Hi there.\n\nalpha beta gamma end.\n\nfour five six seven.';

const _hunks =
    "JSON.parse(document.body.dataset.hunks ?? '[]')"
    ' .reduce((sum, p) => sum + p.hunks.length, 0)';

void main() {
  final env = useEnv();
  late String id;

  Future<void> open() async {
    await env().b.goto('${env().base}/d/?id=$id');
    await env().inEditor();
    await env().textShown();
  }

  Future<List<Object?>> serverIds() async => [
    for (final proposal
        in (await env().draft(id))['proposals']! as List<Object?>)
      (proposal! as Draft)['id'],
  ];

  Future<void> proposalsBack(String what) =>
      env().b.wait('$_hunks > 0', what: what);

  /// A text with two open proposals; their ids.
  setUp(() async {
    final server = env().server;
    id =
        ((await server.post('/api/drafts', {'kind': 'text'}))! as Draft)['id']!
            as String;
    await server.post('/api/drafts/$id/brief', {'brief': 'A note [noq]'});
    await server.post('/api/drafts/$id', {
      'text': _text,
      'claude': <Object?>[],
    }, method: 'PUT');
    await open();
    await env().propose('alpha beta gamma');
    await env().propose('four five');
  });

  test('select all, Backspace, undo: every proposal is back', () async {
    final b = env().b;
    final ids = await serverIds();
    expect(ids, hasLength(2));
    await env().focusText();
    await b.selectAll();
    await b.key('Backspace');
    await b.wait(
      "$_hunks === 0 && document.body.dataset.text === ''",
      what: 'all gone',
    );
    await env().saved(id);
    expect(await serverIds(), isEmpty);
    await b.click('#undo');
    await b.wait(
      'document.body.dataset.text === ${jsonEncode(_text)}',
      what: 'text back',
    );
    await proposalsBack('proposals back');
    await env().saved(id);
    expect(await serverIds(), ids);
    await b.click('#redo');
    await env().hunkCount(0);
    await env().saved(id);
    expect(await serverIds(), isEmpty);
    await b.click('#undo');
    await proposalsBack('undone once more');
    await env().saved(id);
    await open(); // the server kept them, not only this tab
    await proposalsBack('proposals after reload');
    expect(await serverIds(), ids);
  });

  test('reject all can be undone', () async {
    final b = env().b;
    final ids = await serverIds();
    expect(ids, hasLength(2));
    await b.click('#rejectAll');
    await env().hunkCount(0);
    await env().idle();
    await env().saved(id);
    expect(await serverIds(), isEmpty);
    await b.click('#undo');
    await proposalsBack('proposals back');
    await env().saved(id);
    expect(await serverIds(), ids);
    expect(await env().doc(), _text);
    await open();
    await proposalsBack('proposals after reload');
    await b.click('#acceptAll'); // a revived proposal still resolves
    await env().hunkCount(0);
    await env().idle();
    final draft = await env().saved(id);
    expect(draft['proposals'], isEmpty);
    expect(draft['text'], isNot(_text));
  });
}
