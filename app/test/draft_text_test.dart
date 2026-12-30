import 'package:design_system/design_system.dart';
import 'package:draft_studio_app/src/draft_text.dart';
import 'package:draft_studio_app/src/selection_tools.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/draft_kit.dart';

void main() {
  const z = LogicalKeyboardKey.keyZ;
  const y = LogicalKeyboardKey.keyY;

  testWidgets('the draft lies in the text field that all apps share', (
    tester,
  ) async {
    final kit = DraftKit(tester);
    await kit.open();
    final box = find.descendant(
      of: find.byType(DraftText),
      matching: find.byType(InputDecorator),
    );
    InputDecorator look() => tester.widget<InputDecorator>(box);
    // Fill, line and corner are the theme's: nothing here says otherwise.
    final own = look().decoration;
    expect(own.filled, isNull);
    expect(own.fillColor, isNull);
    expect(own.border ?? own.enabledBorder ?? own.focusedBorder, isNull);
    expect(
      find.ancestor(of: box, matching: find.byType(AppCard)),
      findsNothing,
    );
    // The box fills the page, however short the draft is.
    expect(tester.getSize(box), tester.getSize(find.byType(DraftText)));
    expect(look().isFocused, isFalse);
    await kit.select(3);
    expect(look().isFocused, isTrue);
    await kit.close();
  });

  testWidgets('the form beside selected words stands out from the field', (
    tester,
  ) async {
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    for (final brightness in Brightness.values) {
      tester.platformDispatcher.platformBrightnessTestValue = brightness;
      final kit = DraftKit(tester);
      await kit.open();
      await kit.select(4, 7);
      final theme = Theme.of(tester.element(find.byType(SelectionTools)));
      expect(theme.brightness, brightness);
      final card = find.descendant(
        of: find.byType(SelectionTools),
        matching: find.byType(Material),
      );
      expect(
        tester.widget<Material>(card.first).color,
        isNot(theme.inputDecorationTheme.fillColor),
      );
      await kit.close();
    }
  });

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

  testWidgets('a letter typed right after an edit from elsewhere keeps both', (
    tester,
  ) async {
    final kit = DraftKit(tester);
    await kit.open();
    await kit.select(13);
    // The other edit is in the draft and no frame has shown it yet.
    kit.editor.session.type('AAA one two three');
    final shown = tester.testTextInput.editingState!['text']! as String;
    tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: '$shown!',
        selection: TextSelection.collapsed(offset: shown.length + 1),
      ),
    );
    await kit.settle();
    expect(kit.body, 'AAA one two three!');
    await kit.close();
  });

  testWidgets('an edit from elsewhere asks first where the cursor is', (
    tester,
  ) async {
    final kit = DraftKit(tester);
    await kit.open();
    await kit.select(0);
    // He moved the cursor to the end; the browser has not told of it yet.
    kit.browser.cursor = () => tester.testTextInput.updateEditingValue(
      TextEditingValue(
        text: tester.testTextInput.editingState!['text']! as String,
        selection: const TextSelection.collapsed(offset: 13),
      ),
    );
    kit.editor.session.type('AAA one two three');
    expect(kit.shown.selection, const TextSelection.collapsed(offset: 17));
    await kit.settle();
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

  testWidgets('the field says the language of the draft, not of the page', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    for (final (lang, locale) in [
      ('pt-BR', const Locale('pt-BR')),
      (' ', null),
    ]) {
      final kit = DraftKit(tester, lang: lang);
      await kit.open();
      final field = tester.getSemantics(
        find.descendant(
          of: find.byType(DraftText),
          matching: find.byType(EditableText),
        ),
      );
      expect(field.flagsCollection.isTextField, isTrue);
      expect(field.label, 'Draft text');
      expect(field.getSemanticsData().locale, locale);
      await kit.close();
    }
    handle.dispose();
  });
}
