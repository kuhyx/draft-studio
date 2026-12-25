import 'package:draft_studio_app/src/browser.dart';
import 'package:draft_studio_app/src/grafted_text.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/draft_kit.dart';

/// What the browser does with the draft's [clips], and shows the result.
extension on DraftKit {
  TextClips get clips => browser.clips!;

  Future<String?> copy({bool isCut = false}) async {
    final text = clips.copy(isCut: isCut);
    await settle();
    return text;
  }

  Future<bool> paste(String text) async {
    final isDone = clips.paste(text);
    await settle();
    return isDone;
  }

  int get cursor => shown.toBody(shown.selection.extentOffset);
}

void main() {
  testWidgets('copied and cut words are the plain draft', (tester) async {
    final kit = DraftKit(tester, proposals: [change(4, 7, 'zwei')]);
    await kit.open();
    await kit.select(0, 13);
    expect(kit.shown.text, contains(graftLetter));
    expect(await kit.copy(), 'one two three');
    expect(kit.body, 'one two three');
    await kit.select(2, 9);
    expect(await kit.copy(isCut: true), 'e two t');
    expect(kit.body, 'onhree');
    expect(kit.cursor, 2);
    kit.editor.undo();
    await kit.settle();
    expect(kit.body, 'one two three');
    await kit.close();
  });

  testWidgets('with nothing selected the whole line is copied, and pasted '
      'above the current one', (tester) async {
    final kit = DraftKit(tester, text: 'one\ntwo\nthree');
    await kit.open();
    await kit.select(5);
    expect(await kit.copy(), 'two');
    expect(kit.body, 'one\ntwo\nthree');
    await kit.select(10);
    expect(await kit.paste('two'), isTrue);
    expect(kit.body, 'one\ntwo\ntwo\nthree');
    expect(kit.cursor, 14);
    // The same words copied as words go to the cursor.
    await kit.select(4, 7);
    expect(await kit.copy(), 'two');
    await kit.select(0);
    await kit.paste('two');
    expect(kit.body, 'twoone\ntwo\ntwo\nthree');
    await kit.close();
  });

  testWidgets('a line that is cut leaves no empty line', (tester) async {
    final kit = DraftKit(tester, text: 'one\ntwo\nthree');
    await kit.open();
    await kit.select(5);
    expect(await kit.copy(isCut: true), 'two');
    expect(kit.body, 'one\nthree');
    expect(kit.cursor, 4);
    expect(await kit.copy(isCut: true), 'three');
    expect(kit.body, 'one\n');
    // An empty line is a line too.
    expect(await kit.copy(), '');
    expect(await kit.paste(''), isTrue);
    expect(kit.body, 'one\n\n');
    await kit.close();
  });

  testWidgets('pasted text goes over the selection, as one step', (
    tester,
  ) async {
    final kit = DraftKit(tester);
    await kit.open();
    await kit.select(4, 7);
    expect(await kit.paste('a\r\nb\rc$graftLetter'), isTrue);
    expect(kit.body, 'one a\nb\nc three');
    expect(kit.cursor, 9);
    kit.editor.undo();
    await kit.settle();
    expect(kit.body, 'one two three');
    // There is nothing to put in place of the words.
    await kit.select(4, 7);
    expect(await kit.paste(''), isFalse);
    expect(kit.body, 'one two three');
    await kit.close();
  });

  testWidgets('an address pasted over words makes them a link', (tester) async {
    final kit = DraftKit(tester);
    await kit.open();
    await kit.select(4, 7);
    expect(await kit.paste('https://a.pl/x'), isTrue);
    expect(kit.body, 'one [two](https://a.pl/x) three');
    expect(kit.shown.selected, (5, 8));
    await kit.select(0, 3);
    await kit.paste('www.b.pl');
    expect(kit.body, '[one](https://www.b.pl) [two](https://a.pl/x) three');
    await kit.select(kit.body.length);
    await kit.paste('https://c.pl');
    expect(kit.body, endsWith('threehttps://c.pl'));
    // Words that are a link already are replaced.
    await kit.select(1, 4);
    await kit.paste('https://d.pl');
    expect(kit.body, startsWith('[https://d.pl](https://www.b.pl) '));
    await kit.close();
  });

  testWidgets('outside the text the browser copies and pastes itself', (
    tester,
  ) async {
    final kit = DraftKit(tester);
    await kit.open();
    await kit.select(4, 7);
    await kit.tap('ask');
    expect(kit.editor.textFocus.hasFocus, isFalse);
    expect(await kit.copy(), isNull);
    expect(await kit.copy(isCut: true), isNull);
    expect(await kit.paste('x'), isFalse);
    expect(kit.body, 'one two three');
    await kit.close();
    expect(kit.browser.clips, isNull);
  });
}
