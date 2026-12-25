/// The editor helpers of `tests/e2e/env.py`, over the semantics tree and the
/// body marks of app/lib/src/editor_marks.dart. `api` and `post` of env.py are
/// `server.get` and `server.post`; `shot` is `b.screenshot`.
library;

import 'dart:convert';

import 'env.dart';

/// The text of the tooltip tests' sample draft (`tests/e2e/tips.py`).
const tipText =
    'Dear owner,\n\nalpha beta gamma delta and some more words here.\n';

/// A draft as `GET /api/drafts/<id>` answers.
typedef Draft = Map<String, Object?>;

/// Helpers of the editor screen.
extension Editing on Env {
  /// The English name of the control [key]: its `labels` word, else its tip.
  String label(String key) {
    final en = words('en');
    return (en['labels']! as Map<String, Object?>)[key] as String? ??
        (en['tips']! as Map<String, Object?>)[key]! as String;
  }

  /// Waits for the draft's text field.
  Future<Node> textShown() => b.find(label('editor'), role: 'textbox');

  /// The draft's text, once there is some (the field is there before it).
  Future<String> written() async {
    await textShown();
    await b.wait('!!document.body.dataset.text', timeout: 15, what: 'a text');
    return await doc();
  }

  /// Puts the focus in the draft's text, the cursor staying where it is.
  Future<void> focusText() async {
    await textShown();
    await b.focus(label('editor'));
  }

  /// The draft's text as the page holds it; see [shownText] for the field.
  Future<String> doc() async =>
      await b.js('document.body.dataset.text ?? ""') as String? ?? '';

  /// What the text field shows (it says so only with the focus).
  Future<String> shownText() => b.fieldText(label('editor'));

  /// Selects UTF-16 units [start] to [end] of the text.
  Future<void> select(int start, int end) async {
    await focusText();
    await b.select(start, end);
  }

  /// Selects the first [needle] of the text field.
  Future<(int, int)> selectText(String needle) async {
    await focusText();
    return await b.selectText(needle);
  }

  /// Puts the cursor at [at].
  Future<void> caret(int at) => select(at, at);

  /// The body mark [name], decoded; [empty] if there is none.
  Future<Object?> mark(String name, {String empty = '[]'}) async => jsonDecode(
    await b.js('document.body.dataset.$name ?? ${jsonEncode(empty)}')
            as String? ??
        empty,
  );

  /// Claude's parts of the text, joined by `|`.
  Future<String> tinted() async {
    final text = await doc();
    return [
      for (final span in (await mark('claude'))! as List<Object?>)
        if (span case [final int from, final int to]) text.substring(from, to),
    ].join('|');
  }

  /// An expression for [tinted] inside a `wait`.
  String get tintedJs =>
      'JSON.parse(document.body.dataset.claude ?? "[]")'
      ' .map(([f, t]) => (window.__e2e.find(${jsonEncode(label('editor'))}, '
      '"textbox", false)[0]?.value ?? "").slice(f, t)).join("|")';

  /// The open proposals: `{id, from, to, hunks, missing}`.
  Future<List<Map<String, Object?>>> proposals() async =>
      ((await mark('hunks'))! as List<Object?>).cast();

  /// The inserted words of every hunk, in order.
  Future<List<String>> inserts() async => [
    for (final proposal in await proposals())
      for (final hunk in proposal['hunks']! as List<Object?>)
        (hunk! as List<Object?>)[2]! as String,
  ];

  /// Waits until [n] hunks wait for a decision.
  Future<void> hunkCount(int n) => b.wait(
    "JSON.parse(document.body.dataset.hunks ?? '[]')"
    ' .reduce((sum, p) => sum + p.hunks.length, 0) === $n',
    what: '$n hunks',
  );

  /// The draft [id] as the server has it.
  Future<Draft> draft(String id) async =>
      (await server.get('/api/drafts/$id'))! as Draft;

  /// Waits until the page says saved, then the server's draft [id].
  Future<Draft> saved(String id) async {
    await b.wait("document.body.dataset.status === 'saved'", what: 'saved');
    return await draft(id);
  }

  /// The id in the address.
  Future<String> draftId() async =>
      (await b.js("new URLSearchParams(location.search).get('id')"))! as String;

  /// Waits until Claude is done.
  Future<void> idle() =>
      b.wait('!document.body.dataset.busy', timeout: 15, what: 'claude idle');

  /// Selects [needle] and opens the form that says how to change it.
  Future<void> openChange(String needle) async {
    await selectText(needle);
    await b.click('#change');
    await b.wait(
      "window.__e2e.focused()?.tagName === 'TEXTAREA' && "
      "window.__e2e.focused().getAttribute('aria-label') !== "
      '${jsonEncode(label('editor'))}',
      what: 'instruction focus',
    );
  }

  /// Selects [needle] and sends [instruction] for it.
  Future<void> comment(String needle, String instruction) async {
    await openChange(needle);
    await b.type(instruction);
    await b.click('#submit');
  }

  /// Selects [needle], asks Claude to rewrite it (or change it, by
  /// [instruction]) and waits for the diff.
  Future<void> propose(String needle, [String instruction = '']) async {
    if (instruction.isEmpty) {
      await selectText(needle);
      await b.click('#rewrite');
    } else {
      await comment(needle, instruction);
    }
    await idle();
    await b.wait(
      "JSON.parse(document.body.dataset.hunks ?? '[]').length > 0",
      what: 'diff shown',
    );
  }

  /// Waits for the editor of a draft just opened.
  Future<void> inEditor() => b.wait(
    "location.pathname === '/d/' && document.body.dataset.ready === '1'",
    what: 'editor ready',
  );

  /// Starts a [kind] (`mail` or `text`) draft from the list and answers each
  /// intake round until the text shows.
  Future<void> newDraft(
    String kind,
    String brief, [
    List<List<String>> rounds = const [],
  ]) async {
    await b.goto('$base/');
    await b.click(kind == 'mail' ? '#newMail' : '#newText');
    await inEditor();
    await b.fill(label('brief'), brief);
    await b.click('#sendBrief');
    for (final answers in rounds) {
      await b.wait(
        "window.__e2e.find('#answer-', 'textbox', true).length === "
        '${answers.length}',
        what: '${answers.length} questions',
      );
      for (final (n, answer) in answers.indexed) {
        await b.click('#answer-$n', role: 'textbox');
        await b.type(answer);
      }
      await b.click('#sendAnswers');
    }
    await textShown();
  }

  /// A mail draft in the editing phase holding [tipText]; its id.
  Future<String> tipDraft() async {
    final made = await server.post('/api/drafts', {'kind': 'mail'});
    final id = (made! as Draft)['id']! as String;
    await server.post('/api/drafts/$id/brief', {
      'brief': 'Mail to the owner [noq]',
    });
    await server.post('/api/drafts/$id', {
      'text': tipText,
      'claude': <Object?>[],
      'to': '',
      'subject': 'Hi',
    }, method: 'PUT');
    return id;
  }
}
