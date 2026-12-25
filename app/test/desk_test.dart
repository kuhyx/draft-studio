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

String record(String owner, int at, String copy) =>
    jsonEncode({'id': 'd1', 'owner': owner, 'at': at, 'copy': copy});

(String, String) key(String owner) => ('d1', owner);

void main() {
  group('tab copies', () {
    test('takes over what dead tabs left, the newest first', () async {
      final browser = FakeBrowser(
        kept: {
          key('new'): record('new', 2, 'newer'),
          key('old'): record('old', 1, 'older'),
          key('live'): record('live', 3, 'mine'),
          ('else', 'x'): record('x', 4, 'x'),
          key('junk'): '"junk"',
          key('shape'): '[]',
        },
        locks: {'draft-studio-tab-live': Future<void>.value()},
      );
      final copies = await TabCopies.open(browser, draft: 'd1', owner: 'me');
      expect(copies.read(place), 'newer');
      expect(copies.read('other'), isNull);
      expect(copies.orphans, ['older']);
      expect(browser.kept, isNot(contains(key('new'))));
      expect(browser.kept[key('me')], contains('newer'));
      expect(browser.locks, contains('draft-studio-tab-me'));
      await copies.forget();
      expect(copies.orphans, isEmpty);
      expect(browser.kept, isNot(contains(key('old'))));
      expect(browser.kept, contains(key('live')));
      await copies.close(clean: false);
      expect(browser.kept[key('me')], contains('newer'));
      await Future<void>.delayed(Duration.zero);
      expect(browser.locks.keys, ['draft-studio-tab-live']);
    });

    test('of two tabs that open at once, one takes what is left', () async {
      final kept = {
        key('a'): record('a', 1, 'older'),
        key('b'): record('b', 2, 'newer'),
      };
      final locks = <String, Future<void>>{};
      final [one, two] = await Future.wait([
        for (final owner in ['one', 'two'])
          TabCopies.open(
            FakeBrowser(kept: kept, locks: locks),
            draft: 'd1',
            owner: owner,
          ),
      ]);
      expect(one.read(place), 'newer');
      expect(one.orphans, ['older']);
      expect(two.read(place), isNull);
      expect(two.orphans, isEmpty);
      // It dies before it has merged the older one: that is still there.
      await one.close(clean: false);
      await Future<void>.delayed(Duration.zero);
      final next = await TabCopies.open(
        FakeBrowser(kept: kept, locks: locks),
        draft: 'd1',
        owner: 'next',
      );
      expect(next.read(place), 'newer');
      expect(next.orphans, ['older']);
    });

    test('a copy goes only when one with its edits is kept', () async {
      final browser = FakeBrowser(kept: {key('a'): record('a', 1, 'left')})
        ..full = true;
      final copies = await TabCopies.open(browser, draft: 'd1', owner: 'me');
      expect(copies.read(place), 'left');
      expect(browser.kept.keys, [key('a')]);
      browser.full = false;
      await copies.write(place, 'left and more');
      expect(browser.kept.keys, [key('me')]);
      expect(browser.kept[key('me')], contains('left and more'));
      await copies.close(clean: true);
      expect(browser.kept, isEmpty);
    });

    test('opens on what the page before this one left', () async {
      final state = (FakeServer()..write('alpha beta')).state;
      final meta = state['meta']! as Map<String, Object?>;
      Map<String, Object?> old(String owner, int at) => {
        'id': 'd1',
        'owner': owner,
        'at': at,
        'baseVersion': meta['version'],
        'baseText': 'alpha beta',
        'sent': null,
        'text': 'alpha beta ONE',
        'claude': [
          [0, 5],
        ],
        'to': 'ann@example.com',
        'subject': 'Hi',
        'toAuthor': 'you',
        'subjectAuthor': 'you',
        'state': {
          ...state,
          'meta': {...meta, 'lang': 'pl'},
        },
      };
      final browser = FakeBrowser(
        kept: {
          key('new'): jsonEncode(old('new', 2)),
          // Its state had gone on; the edits grew from an older text.
          key('old'): jsonEncode({
            ...old('old', 1),
            'baseVersion': 0,
            'baseText': 'alpha',
            'text': 'alpha TWO',
            'sent': 'alpha T',
          }),
        },
      );
      final copies = await TabCopies.open(browser, draft: 'd1', owner: 'me');
      WorkingCopy read(String? copy) =>
          WorkingCopy.fromJson(seed, jsonDecode(copy!));
      final newest = read(copies.read(place));
      expect(newest.body.text, 'alpha beta ONE');
      expect(newest.body.claude, [(0, 5)]);
      expect(newest.to, 'ann@example.com');
      expect(newest.subject, 'Hi');
      expect(newest.lang, 'pl');
      expect(newest.isDirty, isTrue);
      expect(newest.server!.body.text, 'alpha beta');
      expect(newest.sent, isEmpty);
      final older = read(copies.orphans.single);
      expect(older.body.text, 'alpha TWO');
      expect(older.server!.version, 0);
      expect(older.server!.body.text, 'alpha');
      expect(older.sent, ['alpha T']);
      await copies.close(clean: false);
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
      expect(browser.kept.values.single, contains('Hello there'));
      browser.leave.add(null);
      await desk.keep();
      expect(fake.text, 'Hello there');
      await shut(desk);
      expect(watch.keep, isNull);
      expect(browser.kept, isEmpty);
    });

    test('merges what a dead tab left', () async {
      browser.kept.addAll({
        key('a'): record('a', 1, copyOf('left one')),
        key('b'): record('b', 2, copyOf('left two')),
      });
      final desk = await open();
      await desk.keep();
      expect(browser.kept.keys, isNot(contains(key('a'))));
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
      browser.kept[key('a')] = record('a', 1, copyOf('left one'));
      browser.kept[key('b')] = record('b', 2, copyOf('left two'));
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
      expect(browser.kept, contains(key('a')));
      watch.close();
      await live.close();
    });
  });
}
