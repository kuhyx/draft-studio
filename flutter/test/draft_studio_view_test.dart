import 'package:design_system/design_system.dart';
import 'package:draft_studio/draft_studio.dart';
import 'package:draft_studio/src/draft_editor.dart';
import 'package:draft_studio/src/notice.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/editor_screen.dart';
import 'support/fake_server.dart';

void main() {
  setUpScreen();

  testWidgets('opens the draft and saves each edit', (tester) async {
    await show(tester);
    expect(find.byTooltip('Saved on your PC'), findsOneWidget);
    expect(server.text, 'one two three');
    await tester.enterText(field('To'), 'new@y.z');
    await tester.enterText(field('Subject'), 'Hi');
    await tester.enterText(field('Text'), 'one two three four');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(server.text, 'one two three four');
    expect((server.to, server.subject), ('new@y.z', 'Hi'));
    await close(tester);
  });

  testWidgets('a text has no recipient and no Gmail', (tester) async {
    await show(
      tester,
      seed: const DraftSeed(key: 'a/t', text: 'note', isMail: false),
    );
    expect(field('To'), findsNothing);
    expect(find.byTooltip('Put it in your Gmail drafts'), findsNothing);
    await close(tester);
  });

  testWidgets('takes the recipient from another device', (tester) async {
    await show(tester);
    server
      ..to = 'other@y.z'
      ..write('zero one two three');
    controller(tester).selection = const TextSelection(
      baseOffset: 4,
      extentOffset: 7,
    );
    await tester.pump(DraftEditor.every);
    await tester.pumpAndSettle();
    expect(find.text('other@y.z'), findsOneWidget);
    // The same words stay selected.
    expect(controller(tester).selected, (9, 12));
    await close(tester);
  });

  testWidgets('undo and redo, with the keyboard too', (tester) async {
    await show(tester);
    await tester.enterText(field('Text'), 'one two three four');
    await tester.pump();
    await tap(tester, 'Undo');
    expect(controller(tester).text, 'one two three');
    await tap(tester, 'Redo');
    expect(controller(tester).text, 'one two three four');
    await tester.tap(field('Text'));
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    expect(controller(tester).text, 'one two three');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(controller(tester).text, 'one two three four');
    await close(tester);
  });

  testWidgets('approves, and only then Gmail takes it', (tester) async {
    await show(tester);
    await tap(tester, 'Put it in your Gmail drafts');
    expect(find.text(DraftNotice.notApproved.text), findsOneWidget);
    await tap(tester, 'Approve this text');
    expect(server.approved, isTrue);
    await tap(tester, 'Put it in your Gmail drafts');
    expect(find.text(DraftNotice.inGmail.text), findsOneWidget);
    await tap(tester, 'Take the approval back');
    expect(server.approved, isFalse);
    await close(tester);
  });

  testWidgets('says when the PC is off, and goes on later', (tester) async {
    await show(tester);
    server.before = (_, _) => throw off;
    await tester.enterText(field('Text'), 'one two three four');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    server.before = (path, _) => reply({'error': 'server'}, 500);
    await tap(tester, 'Only on this device: your PC does not answer');
    server.before = null;
    await tap(tester, 'Only on this device: Draft Studio refused it');
    expect(find.byTooltip('Saved on your PC'), findsOneWidget);
    expect(server.text, 'one two three four');
    await close(tester);
  });

  testWidgets('lets him sign in without leaving the draft', (tester) async {
    link.state = LinkState.signIn;
    await show(tester);
    await tester.enterText(field('Text'), 'mine');
    await tester.pumpAndSettle();
    expect(find.byTooltip('Only on this device so far'), findsOneWidget);
    await tester.tap(find.byTooltip('Sign in'));
    await tester.pumpAndSettle();
    link.state = LinkState.open;
    await tester.tap(find.text('Let me in'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Sign in'), findsNothing);
    expect(server.text, 'mine');
    await close(tester);
  });

  testWidgets('says when this build knows no way', (tester) async {
    link.state = LinkState.notConfigured;
    await show(tester);
    expect(find.textContaining('cannot reach your PC'), findsOneWidget);
    await close(tester);
  });

  testWidgets('rests while the app is in the background', (tester) async {
    await show(tester);
    final before = server.calls.length;
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump(DraftEditor.every * 3);
    expect(server.calls, hasLength(before));
    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();
    expect(server.calls, hasLength(before + 1));
    await close(tester);
  });

  testWidgets('brings an earlier text back', (tester) async {
    await show(tester);
    await more(tester, 'Earlier texts');
    expect(find.text('No earlier texts'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    server.write('one\ntwo\nthree\nfour\nfive');
    server.write('something else');
    await tester.pump(DraftEditor.every);
    await tester.pumpAndSettle();
    await more(tester, 'Earlier texts');
    final long = find.text('one\ntwo\nthree\nfour\nfive');
    expect(tester.widget<Text>(long).maxLines, 3);
    await tester.tap(long);
    await tester.pump();
    expect(tester.widget<Text>(long).maxLines, isNull);
    await tester.tap(find.byTooltip('Bring this text back').first);
    await tester.pumpAndSettle();
    expect(find.text(DraftNotice.restored.text), findsOneWidget);
    expect(controller(tester).text, 'one\ntwo\nthree\nfour\nfive');
    await tap(tester, 'Undo');
    expect(controller(tester).text, 'something else');
    server.before = (_, _) => throw off;
    await more(tester, 'Earlier texts');
    expect(find.text(DraftNotice.offline.text), findsOneWidget);
    await close(tester);
  });

  testWidgets('leaving at once is fine', (tester) async {
    await tester.pumpWidget(DraftStudioView(seed: seed, link: link));
    await close(tester);
    expect(link.checks, 0);
  });

  testWidgets('shows a letter that is still being composed', (tester) async {
    await show(tester);
    await tester.tap(field('Text'));
    await tester.pump();
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'one two threes',
        selection: TextSelection.collapsed(offset: 14),
        composing: TextRange(start: 8, end: 14),
      ),
    );
    await tester.pump();
    expect(parts(tester).map((part) => part.$1), contains('three'));
    expect(parts(tester).last.$2!.decoration, TextDecoration.underline);
    // Before the session hears of a letter, the field shows it plainly.
    controller(tester).text = 'x';
    final span = controller(tester).buildTextSpan(
      context: tester.element(field('Text')),
      withComposing: false,
    );
    expect(span.toPlainText(), 'x');
    await close(tester);
  });

  testWidgets('fits a small phone with large text', (tester) async {
    link.state = LinkState.signIn;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await show(tester, size: const Size(320, 568));
    await tap(tester, 'Ask Claude a question');
    expect(tester.takeException(), isNull);
    await close(tester);
  });
}
