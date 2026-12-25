import 'dart:convert';

import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/editor_scope.dart';
import 'package:draft_studio_app/src/held_state.dart';

/// Writes what [editor] shows on the page's body, where the tests in a real
/// browser read it: the page itself is only a picture.
void markEditor(Editor editor) {
  final Editor(:session, :studio, :isMail, :isBusy) = editor;
  final waiting = session.held.list.length;
  final last = session.signals.value.lastOrNull;
  <String, String?>{
    'busy': isBusy ? '1' : null,
    'held': waiting == 0 ? null : '$waiting',
    // Where held answers are about, and which place is lit by its card.
    'spans': waiting == 0
        ? null
        : jsonEncode([
            for (final answer in session.held.list)
              if (HeldDesk.of(editor).place(answer) case (final from, final to))
                [answer.id, from, to, editor.litHeld.value == answer.id],
          ]),
    'kind': isMail ? 'mail' : 'text',
    // A field puts its text in the page only while it has the focus.
    'text': session.body.text,
    'claude': jsonEncode([
      for (final (from, to) in session.body.claude) [from, to],
    ]),
    'hunks': jsonEncode([
      for (final proposal in session.proposals)
        {
          'id': proposal.id,
          'from': proposal.from,
          'to': proposal.to,
          'hunks': [
            for (final Splice(:from, :to, :insert) in session.hunksOf(proposal))
              [from, to, insert],
          ],
          'missing': proposal.missing,
        },
    ]),
    'signal': last?.kind.name,
  }.forEach(studio.browser.mark);
}

/// Takes the marks of an editor off the page again.
void unmarkEditor(Editor editor) {
  for (final name in const [
    'ready',
    'busy',
    'held',
    'spans',
    'kind',
    'text',
    'claude',
    'hunks',
    'signal',
  ]) {
    editor.studio.browser.mark(name, null);
  }
}
