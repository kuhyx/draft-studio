import 'dart:async';

import 'package:draft_studio_app/src/held_cards.dart';
import 'package:draft_studio_app/src/icon_paths.dart';
import 'package:draft_studio_app/src/icons.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'support/held_kit.dart';
import 'support/held_server.dart';

void main() {
  testWidgets('every word and address of a full card is there', (tester) async {
    final fake = HeldServer([
      answer(
        requests: [press(), writes()],
        login: ['https://panel.example'],
        busy: true,
        failed: [
          {'key': 'shot-1', 'reason': 'no-target'},
        ],
      ),
    ]);
    await showHeld(tester, fake);
    const counts = {
      'enlarge': 2,
      'reasonSubmit': 1,
      'reasonRequest': 3,
      'preflight': 1,
      // One for the press, one for each of the three writes.
      'deny': 4,
      'allow': 4,
      'denyRest': 1,
      'allowRest': 1,
      'sendGrant': 1,
      'login': 1,
      // Beside the login, the busy row and the failed shots.
      'retry': 3,
      'heldBusy': 1,
      'missingImage': 1,
      'close': 1,
    };
    for (final MapEntry(:key, :value) in counts.entries) {
      expect(
        find.bySemanticsIdentifier(key),
        findsNWidgets(value),
        reason: key,
      );
    }
    for (final text in ['panel.example', 'shot-1 no-target']) {
      expect(find.text(text), findsOneWidget);
      // Each line is read by itself.
      expect(find.bySemanticsLabel(text), findsOneWidget);
    }
    for (final line in [
      'POST $url',
      'POST $url&n=1',
      'DELETE $url&n=2',
      'PUT $url&n=3',
    ]) {
      expect(find.textContaining(line, findRichText: true), findsWidgets);
    }
    expect(fake.posts, isEmpty);
  });

  testWidgets('two presses of send make one call', (tester) async {
    final fake = HeldServer([
      answer(requests: [writes()]),
    ]);
    await showHeld(tester, fake);
    await tapKey(tester, 'allow-rest-r2');
    fake.slow = Completer();
    await tester.ensureVisible(byKey('send-r2'));
    await tester.pump();
    await tester.tap(byKey('send-r2'));
    await tester.tap(byKey('send-r2'));
    await settle(tester);
    await tester.tap(byKey('send-r2'));
    fake.slow!.complete();
    await settle(tester);
    expect(fake.posts, ['/api/captures/r2/grant {}']);
  });

  testWidgets('on a phone a finger reaches the last request', (tester) async {
    final fake = HeldServer([
      answer(requests: [press(), writes()]),
    ]);
    await showHeld(tester, fake, size: const Size(390, 844));
    final last = find.bySemanticsIdentifier('allow').last;
    final place = tester.getRect(find.byType(HeldCards));
    // Cut off by the edge of its place, so there is something to scroll.
    expect(tester.getRect(last).bottom, greaterThan(place.bottom));
    await tester.drag(find.byType(HeldCards), const Offset(0, -300));
    await settle(tester);
    expect(tester.getRect(last).bottom, lessThanOrEqualTo(place.bottom));
    expect(last.hitTestable(), findsOneWidget);
  });

  testWidgets('on a phone the picture stands beside a refused press', (
    tester,
  ) async {
    final fake = HeldServer([
      answer(requests: [press()]),
    ]);
    // Bytes that are no picture show the crossed-out one.
    fake.server.answers['/api/captures/r1/shot'] = (_) =>
        http.Response.bytes([1, 2, 3], 200);
    await showHeld(tester, fake, size: const Size(400, 900));
    await tester.runAsync(() => Future<void>.delayed(Durations.short4));
    await settle(tester);
    expect(
      tester.getTopRight(byKey('zoom-r1')).dx,
      lessThan(tester.getTopLeft(byKey('detail-r1')).dx),
    );
    expect(
      find.descendant(
        of: byKey('zoom-r1'),
        matching: find.byWidgetPredicate(
          (w) => w is LineIcon && w.name == 'imageOff',
        ),
      ),
      findsOneWidget,
    );
    await tapKey(tester, 'grant-r1');
    expect(fake.posts, ['/api/captures/r1/grant {}']);
  });

  testWidgets('on a phone the buttons for all rows stand beside a small '
      'picture', (tester) async {
    final fake = HeldServer([
      answer(requests: [writes()]),
    ]);
    await showHeld(tester, fake, size: const Size(390, 844));
    final picture = tester.getRect(byKey('zoom-r2'));
    expect(picture.width, 120);
    final send = tester.getRect(byKey('send-r2'));
    expect(send.left, greaterThan(picture.right));
    expect(send.bottom, lessThan(844));
    expect(
      tester.getTopLeft(byKey('pair-r2-0')).dy,
      greaterThanOrEqualTo(picture.bottom),
    );
  });

  testWidgets('deny the rest fills only; send then denies', (tester) async {
    final fake = HeldServer([
      answer(requests: [writes()]),
    ]);
    await showHeld(tester, fake);
    await tapKey(tester, 'deny-rest-r2');
    expect(fake.posts, isEmpty);
    await tapKey(tester, 'send-r2');
    expect(fake.posts.single, startsWith('/api/captures/r2/deny'));
  });

  test('every icon uses only what the pen can read', () {
    // An unknown command would be read for ever and freeze the page.
    for (final MapEntry(:key, :value) in iconPaths.entries) {
      expect(value, matches(r'^[MmLlHhVvAaCcZzO0-9 .,;-]+$'), reason: key);
    }
  });
}
