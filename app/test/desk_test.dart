import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/build_watch.dart';
import 'package:draft_studio_app/src/desk.dart';
import 'package:draft_studio_app/src/live.dart';
import 'package:draft_studio_app/src/tab_copies.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../../flutter/test/support/fake_server.dart';
import 'support/fake_browser.dart';

const DraftSeed seed = DraftSeed.listed(id: 'd1', isMail: false);
final String place = seed.place;

String copyOf(String text) =>
    jsonEncode((WorkingCopy(seed)..type(text, DateTime(2026))).toJson());

String record(String owner, int at, String copy, {String? where}) => jsonEncode(
  {'owner': owner, 'place': where ?? place, 'at': at, 'copy': copy},
);

String key(String owner) => 'draft-studio.copy/$owner/$place';

/// Has room for [left] more refused writes: then writes go through again.
class TightBrowser extends FakeBrowser {
  new({super.stored, super.locks});

  int refuse = 0;

  @override
  bool write(String key, String? value) {
    if (value != null && refuse > 0) {
      refuse--;
      return false;
    }
    return super.write(key, value);
  }
}

void main() {
  group('tab copies', () {
    test('takes over what dead tabs left, the newest first', () async {
      final browser = FakeBrowser(
        stored: {
          key('old'): record('old', 1, 'older'),
          key('new'): record('new', 2, 'newer'),
          key('live'): record('live', 3, 'mine'),
          key('else'): record('else', 4, 'x', where: 'other'),
          key('junk'): 'junk',
          key('shape'): '[]',
        },
        locks: {'draft-studio-tab-live': Future<void>.value()},
      );
      final copies = await TabCopies.open(browser, place: place, owner: 'me');
      expect(copies.read(place), 'newer');
      expect(copies.read('other'), isNull);
      expect(copies.orphans, ['older']);
      expect(browser.stored.containsKey(key('new')), isFalse);
      expect(browser.stored[key('me')], contains('newer'));
      expect(browser.locks, contains('draft-studio-tab-me'));
      copies.forget();
      expect(browser.stored.containsKey(key('old')), isFalse);
      copies.close(clean: false);
      expect(browser.stored, contains(key('me')));
      await Future<void>.delayed(Duration.zero);
      expect(browser.locks, isNot(contains('draft-studio-tab-me')));
    });

    test('with no room, clean copies of dead tabs go', () async {
      final fake = FakeServer()
        ..write('server text')
        ..version = 0;
      final clean = jsonEncode({
        'server': fake.state,
        'text': 'server text',
        'claude': <Object?>[],
        'to': '',
        'subject': '',
        'revive': <Object?>[],
        'drop': <Object?>[],
        'sent': <Object?>[],
      });
      expect(WorkingCopy.fromJson(seed, jsonDecode(clean)).isDirty, isFalse);
      final browser = TightBrowser(
        locks: {'draft-studio-tab-live': Future<void>.value()},
      );
      final copies = await TabCopies.open(browser, place: place, owner: 'me');
      browser.stored.addAll({
        key('clean'): record('clean', 1, clean),
        key('dirty'): record('dirty', 1, copyOf('unsaved')),
        key('live'): record('live', 1, clean),
        key('broken'): record('broken', 1, '{}'),
        key('junk'): 'junk',
      });
      browser.refuse = 1;
      await copies.write(place, 'now');
      expect(
        browser.stored.keys,
        unorderedEquals([key('dirty'), key('live'), key('me')]),
      );
      copies.close(clean: true);
      expect(browser.stored, isNot(contains(key('me'))));
    });
  });

  group('desk', () {
    late FakeServer fake;
    late FakeBrowser browser;
    late LiveFeed live;
    late BuildWatch watch;
    var down = false;

    setUp(() {
      down = false;
      fake = FakeServer()
        ..write('Hello')
        ..version = 0
        ..before = (path, body) {
          if (down) throw http.ClientException('no server');
          return null;
        };
      browser = FakeBrowser();
    });

    Future<Desk> open() async {
      live = LiveFeed(browser);
      watch = BuildWatch(fake.client, browser, every: const Duration(days: 1));
      final desk = await Desk.open(
        id: 'd1',
        browser: browser,
        api: fake.api,
        live: live,
        watch: watch,
        random: Random(1),
      );
      await desk.connect();
      return desk;
    }

    Future<void> shut(Desk desk) async {
      await desk.close();
      watch.close();
      await live.close();
    }

    /// Cancelling a stream answers a future of the real zone, so closing only
    /// goes on in a widget test when both zones get their turns.
    Future<void> shutInFakeTime(WidgetTester tester, Desk desk) async {
      var closed = false;
      unawaited(shut(desk).then((_) => closed = true));
      for (var turn = 0; turn < 20 && !closed; turn++) {
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
      }
      expect(closed, isTrue);
    }

    test('saves typing, and keeps a copy until then', () async {
      final desk = await open();
      expect(desk.session.body.text, 'Hello');
      expect(watch.keep, isNotNull);
      desk.session.type('Hello there');
      expect(browser.stored.values.single, contains('Hello there'));
      browser.leave.add(null);
      await desk.keep();
      expect(fake.text, 'Hello there');
      await shut(desk);
      expect(watch.keep, isNull);
      expect(browser.stored, isEmpty);
    });

    test('merges what a dead tab left', () async {
      browser.stored.addAll({
        key('a'): record('a', 1, copyOf('left one')),
        key('b'): record('b', 2, copyOf('left two')),
      });
      final desk = await open();
      await desk.keep();
      expect(browser.stored.keys, isNot(contains(key('a'))));
      await shut(desk);
    });

    testWidgets('tries a dead server again', (tester) async {
      // Made here: a stream made outside the fake time never ends in it.
      browser = FakeBrowser();
      final desk = await open();
      down = true;
      desk.session.type('kept');
      await desk.keep();
      expect(desk.session.status, DraftStatus.offline);
      down = false;
      await tester.pump(Desk.retryAfter);
      await tester.pump(const Duration(seconds: 1));
      expect(fake.text, 'kept');
      await shutInFakeTime(tester, desk);
    });

    testWidgets('asks for held answers, ever more rarely', (tester) async {
      // Made here: a stream made outside the fake time never ends in it.
      browser = FakeBrowser();
      fake.held = [
        {
          'id': 'h1',
          'requests': <Object?>[],
          'login': ['https://example.org'],
          'busy': false,
          'tries': 0,
          'failed': <Object?>[],
        },
      ];
      final desk = await open();
      await desk.session.held.look(fake.api, 'd1');
      expect(desk.session.held.list, isNotEmpty);
      int asked() => fake.calls.where((c) => c.endsWith('/held')).length;
      var before = asked();
      await tester.pump(const Duration(seconds: 1));
      expect(asked(), before + 1);
      before = asked();
      await tester.pump(const Duration(seconds: 1));
      expect(asked(), before);
      desk.poke();
      await tester.pump(const Duration(seconds: 1));
      expect(asked(), before + 1);
      // Far past the slowest pause, it still asks.
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(seconds: 16));
      }
      before = asked();
      await tester.pump(const Duration(seconds: 15));
      expect(asked(), greaterThan(before));
      // Hidden, it does not ask; shown again, it asks at once.
      browser.hidden = true;
      before = asked();
      await tester.pump(const Duration(seconds: 40));
      expect(asked(), before);
      browser
        ..hidden = false
        ..show.add(null);
      await tester.pump();
      expect(asked(), before + 1);
      // An answer that failed only waits for the user.
      fake.held.single['failed'] = <Object?>[
        {'key': 'shot', 'reason': 'gone'},
      ];
      await desk.session.held.look(fake.api, 'd1');
      await tester.pump(const Duration(seconds: 16));
      before = asked();
      browser.show.add(null);
      await tester.pump(const Duration(seconds: 40));
      expect(asked(), before);
      await shutInFakeTime(tester, desk);
    });

    test('a change on the server is fetched', () async {
      final desk = await open();
      fake
        ..write('From elsewhere')
        ..version = 1;
      browser.served.add('{"id": "d1"}');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(desk.session.body.text, 'From elsewhere');
      await shut(desk);
    });

    test('closed while it connects, it merges nothing', () async {
      browser.stored[key('a')] = record('a', 1, copyOf('left one'));
      browser.stored[key('b')] = record('b', 2, copyOf('left two'));
      live = LiveFeed(browser);
      watch = BuildWatch(fake.client, browser, every: const Duration(days: 1));
      final desk = await Desk.open(
        id: 'd1',
        browser: browser,
        api: fake.api,
        live: live,
        watch: watch,
      );
      final connecting = desk.connect();
      final closing = desk.close();
      await connecting;
      await closing;
      expect(browser.stored, contains(key('a')));
      watch.close();
      await live.close();
    });
  });
}
