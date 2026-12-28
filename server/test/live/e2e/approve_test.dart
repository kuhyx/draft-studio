/// Approve toggle (`tests/e2e/test_approve.py`): one click approves the shown
/// text on disk, an edit drops it, a second click undoes it.
@Tags(['live'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'editor.dart';
import 'env.dart';

void main() {
  final env = useEnv();

  /// The outbound hook's check on the files.
  bool hookAllows(String id) {
    final folder = p.join(env().server.data, 'drafts', id);
    final meta = jsonDecode(
      File(p.join(folder, 'meta.json')).readAsStringSync(),
    ) as Draft;
    final digest = sha256.convert(
      File(p.join(folder, 'draft.md')).readAsBytesSync(),
    );
    return meta['phase'] == 'approved' && meta['approvedSha256'] == '$digest';
  }

  test('approve, an edit drops it', () async {
    final Env(:b, :base, :server) = env();
    final made = await server.post('/api/drafts', {'kind': 'mail'});
    final id = (made! as Draft)['id']! as String;
    await b.goto('$base/d/?id=$id');
    await env().inEditor();
    await b.find('#brief', role: 'textbox');
    // Nothing to approve during the brief.
    expect(await b.all(label: '#approve'), isEmpty);
    await server.post('/api/drafts/$id', {
      'text': 'Hello Anna,\nsee you Friday.',
      'phase': 'editing',
    }, method: 'PUT');
    await b.goto('$base/d/?id=$id');
    final doc = await env().written();
    // `toggled` is the button's aria-pressed.
    String state(bool on) =>
        "window.__e2e.find('#approve', null, false)[0]?.getAttribute( "
        "'aria-checked') === '$on'";
    await b.wait(state(false), what: 'not approved');
    // Type, then approve at once: the click saves first, so the approved hash
    // covers the new text.
    await env().caret(doc.length);
    await b.type(' Bye.');
    final button = await b.click('#approve');
    await b.wait(state(true), what: 'approved');
    // Only the icon: the node is named by the label and holds no other text.
    expect((await b.find('#approve')).name, env().label('approve'));
    var draft = await env().draft(id);
    expect(draft['approved'], isTrue);
    expect(draft['text'], endsWith('Friday. Bye.'));
    expect(hookAllows(id), isTrue);
    await env().textShown(); // still editable while approved
    final approvedIcon = await b.pixels(button);
    await b.screenshot('approve-on');
    // Reload keeps the state.
    await b.goto('$base/d/?id=$id');
    await b.wait(state(true), what: 'approved after reload');
    // Any edit drops the approval, on disk and on the button.
    await env().written();
    await env().caret(0);
    await b.type('Hi! ');
    await b.wait(state(false), what: 'approval dropped');
    expect(await b.pixels(await b.find('#approve')), isNot(approvedIcon));
    // The button drops it with the first letter, the server with the save.
    draft = await env().saved(id);
    expect((draft['meta']! as Draft)['phase'], 'editing');
    expect(hookAllows(id), isFalse);
    // Approve again, then take it back with a second click.
    await b.click('#approve');
    await b.wait(state(true), what: 'approved again');
    await b.click('#approve');
    await b.wait(state(false), what: 'unapproved');
    await b.wait("document.body.dataset.status === 'saved'", what: 'saved');
    expect(hookAllows(id), isFalse);
    final history = (await server.get('/api/drafts/$id/history'))! as Draft;
    final kinds = [
      for (final v in history['versions']! as List<Object?>)
        (v! as Draft)['type'],
    ];
    expect(kinds.where((k) => k == 'approve'), hasLength(2));
    expect(kinds.last, 'unapprove');
  });
}
