/// Flow 1 (`tests/e2e/test_flow_create.py`).
@Tags(['live'])
library;

import 'editor.dart';
import 'env.dart';

void main() {
  final env = useEnv();

  test('c1 the list page has only icons, named for a screen reader', () async {
    final Env(:b, :base) = env();
    await b.goto('$base/');
    await b.find('#newMail', role: 'button');
    expect((await b.find('#newMail')).name, 'New mail draft');
    // The page is a canvas: its painted text is not in the DOM. What can be
    // seen from here is that everything it names is a button, the status or the
    // page itself (its name is for a screen reader only).
    final text = [
      for (final n in await b.all())
        if (n.name.isNotEmpty &&
            n.role != 'button' &&
            n.name != 'Draft Studio' &&
            !n.id.startsWith('status-'))
          n.name,
    ];
    expect(text, isEmpty, reason: 'visible chrome text');
    await b.screenshot('c1-list-empty');
  });

  test('c3 create a mail and a text', () async {
    final Env(:b, :base, :server) = env();
    await b.click('#newText');
    await env().inEditor();
    await b.find('#brief', role: 'textbox');
    expect(await b.all(label: '#to'), isEmpty);
    expect(await b.all(label: '#gmail'), isEmpty); // C26
    await b.goto('$base/');
    await b.click('#newMail');
    await env().inEditor();
    await b.find('#brief', role: 'textbox');
    await b.find('#to', role: 'textbox');
    await b.find('#gmail', role: 'button');
    final list = (await server.get('/api/drafts'))! as Draft;
    expect(
      [for (final d in list['drafts']! as List<Object?>) (d! as Draft)['kind']]
        ..sort((a, b) => '$a'.compareTo('$b')),
      ['mail', 'text'],
    );
  });

  test('c4 c5 intake rounds, then the draft', () async {
    final b = env().b;
    await b.click('#brief', role: 'textbox');
    await b.type('Mail to the venue owner about renting the room [2rounds]');
    await b.click('#sendBrief');
    const answers = "window.__e2e.find('#answer-', 'textbox', true).length";
    await b.wait('$answers === 2', what: 'round 1');
    await b.screenshot('c4-intake-round1');
    await b.click('#answer-0', role: 'textbox');
    await b.type('Anna Nowak');
    await b.click('#answer-1', role: 'textbox');
    await b.type('Warm and short');
    await b.click('#sendAnswers');
    await b.wait('$answers === 1', what: 'round 2');
    await b.click('#answer-0', role: 'textbox');
    await b.type('Friday');
    await b.click('#sendAnswers');
    final doc = await env().written();
    expect(doc, allOf(contains('Anna Nowak'), contains('Friday')));
    expect(await env().shownText(), doc);
    expect(await b.fieldText('#subject'), endsWith('Subject from Claude'));
    // The author mark is only a colour on the page: read it from the server.
    final state = await env().saved(await env().draftId());
    expect((state['meta']! as Draft)['subjectAuthor'], 'claude');
    // C6: the whole first draft is Claude text, tinted.
    expect(
      (await env().tinted()).replaceAll('|', '').replaceAll('\n', ''),
      doc.replaceAll('\n', ''),
    );
    await b.screenshot('c4-first-draft');
  });

  test('c6 c15 your typing is plain', () async {
    final b = env().b;
    await env().caret('Draft for Mail'.length);
    await b.type(' (MINE)');
    await b.wait('!${env().tintedJs}.includes("MINE")');
    expect(await env().doc(), contains('(MINE)'));
    expect(await env().tinted(), isNot(contains('MINE')));
    // Delete and paste freely anywhere.
    await env().caret((await env().doc()).length);
    await b.key('Backspace');
    await b.type('s!');
    await b.type('\nPasted line.');
    final state = await env().saved(await env().draftId());
    expect(state['text'], await env().doc());
    expect(state['text'], endsWith('regards!\nPasted line.'));
    await b.screenshot('c6-tint');
  });

  test('c7 the toolbar shows on any span', () async {
    final b = env().b;
    final doc = await env().doc();
    final anna = doc.indexOf('Anna');
    final spans = [
      (0, 1),
      (anna, anna + 4),
      (0, doc.indexOf('.') + 1),
      (0, doc.length),
    ];
    for (final (start, end) in spans) {
      await env().select(start, end);
      for (final id in ['#ask', '#rewrite', '#change']) {
        await b.find(id, role: 'button');
      }
    }
    await b.screenshot('c7-toolbar');
  });

  test('c8 c9 an ask goes to the panel and survives a reload', () async {
    final Env(:b, :server) = env();
    final before = await env().doc();
    await env().selectText('Anna Nowak');
    await b.click('#ask');
    await b.wait("window.__e2e.focused()?.tagName === 'TEXTAREA'");
    await b.type('Is the name right?');
    await b.click('#submit');
    await env().idle();
    await b.find("[en] About 'Anna Nowak'", contains: true);
    expect(await env().doc(), before);
    await b.screenshot('c8-ask-panel');
    await b.goto((await b.js('location.href'))! as String);
    await b.find("[en] About 'Anna Nowak'", contains: true);
    final id = await env().draftId();
    final history = (await server.get('/api/drafts/$id/history'))! as Draft;
    expect(
      history['versions'],
      contains(
        allOf(
          containsPair('type', 'ask'),
          containsPair('question', 'Is the name right?'),
        ),
      ),
    );
  });
}
