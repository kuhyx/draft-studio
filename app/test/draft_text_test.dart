import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/draft_kit.dart';

void main() {
  const z = LogicalKeyboardKey.keyZ;
  const y = LogicalKeyboardKey.keyY;

  group('one step of the page for one', () {
    for (final (name, back, again)
        in <
          (
            String,
            Future<void> Function(DraftKit),
            Future<void> Function(DraftKit),
          )
        >[
          (
            'Ctrl+Z and Shift+Ctrl+Z',
            (kit) => kit.press(z, control: true),
            (kit) => kit.press(z, control: true, shift: true),
          ),
          (
            'Meta+Z and Ctrl+Y',
            (kit) => kit.press(z, meta: true),
            (kit) => kit.press(y, control: true),
          ),
          (
            "the browser's own undo and redo",
            (kit) async => Actions.invoke(
              kit.fieldContext,
              const UndoTextIntent(SelectionChangedCause.keyboard),
            ),
            (kit) async => Actions.invoke(
              kit.fieldContext,
              const RedoTextIntent(SelectionChangedCause.keyboard),
            ),
          ),
        ]) {
      testWidgets(name, (tester) async {
        final kit = DraftKit(
          tester,
          proposals: [change(0, 3, 'eins'), change(4, 7, 'zwei', id: 2)],
        );
        await kit.open();
        await kit.select(13);
        for (final one in [...kit.editor.session.proposals]) {
          kit.editor.session.accept(
            kit.editor.session.proposals.firstWhere((now) => now.id == one.id),
          );
          await kit.settle();
        }
        expect(kit.body, 'eins zwei three');
        await back(kit);
        expect(kit.body, 'eins two three');
        await back(kit);
        expect(kit.body, 'one two three');
        await again(kit);
        expect(kit.body, 'eins two three');
        await kit.close();
      });
    }
  });

  testWidgets('all text away, then undo: every change is back', (tester) async {
    final kit = DraftKit(
      tester,
      proposals: [change(0, 3, 'eins'), change(8, 13, 'drei', id: 2)],
    );
    await kit.open();
    await kit.select(0, 13);
    await kit.press(LogicalKeyboardKey.backspace);
    expect(kit.body, isEmpty);
    expect(kit.editor.session.proposals, isEmpty);
    await kit.press(z, control: true);
    expect(kit.body, 'one two three');
    expect([for (final one in kit.editor.session.proposals) one.id], [1, 2]);
    expect(kit.button('acceptHunk'), findsNWidgets(2));
    await kit.close();
  });

  testWidgets('undo brings back all that he rejected at once', (tester) async {
    final kit = DraftKit(
      tester,
      proposals: [change(0, 3, 'eins'), change(8, 13, 'drei', id: 2)],
    );
    await kit.open();
    await kit.select(5);
    await kit.tap('rejectAll');
    await kit.settle();
    expect(kit.button('acceptHunk'), findsNothing);
    await kit.press(z, control: true);
    expect(kit.button('acceptHunk'), findsNWidgets(2));
    expect(kit.body, 'one two three');
    await kit.close();
  });

  testWidgets('typing inside a change drops it, not the text', (tester) async {
    final kit = DraftKit(tester, proposals: [change(4, 7, 'zwei')]);
    await kit.open();
    await kit.select(5);
    await kit.write('x');
    expect(kit.body, 'one txwo three');
    expect(kit.editor.session.proposals, isEmpty);
    expect(kit.button('acceptHunk'), findsNothing);
    await kit.close();
  });

  testWidgets("what he types is his, inside Claude's words too", (
    tester,
  ) async {
    final kit = DraftKit(
      tester,
      claude: [
        [0, 13],
      ],
    );
    await kit.open();
    await kit.select(4);
    await kit.write('MINE ');
    expect(kit.body, 'one MINE two three');
    expect(kit.editor.session.body.claude, [(0, 4), (9, 18)]);
    await tester.pump(const Duration(seconds: 1));
    await kit.settle();
    expect(kit.text, 'one MINE two three');
    expect(kit.claude, [
      [0, 4],
      [9, 18],
    ]);
    await kit.close();
  });

  testWidgets('grafts at one place stand in the order of the list', (
    tester,
  ) async {
    final kit = DraftKit(
      tester,
      proposals: [change(3, 3, ' first'), change(3, 3, ' second', id: 2)],
    );
    await kit.open();
    final first = tester.getTopLeft(find.textContaining('first'));
    final second = tester.getTopLeft(find.textContaining('second'));
    expect(first.dy, second.dy);
    expect(first.dx, lessThan(second.dx));
    expect(kit.body, 'one two three');
    await kit.close();
  });
}
