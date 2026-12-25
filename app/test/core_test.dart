import 'dart:convert';

import 'package:draft_studio_app/src/build_watch.dart';
import 'package:draft_studio_app/src/live.dart';
import 'package:draft_studio_app/src/router.dart';
import 'package:draft_studio_app/src/words.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/fake_browser.dart';
import 'support/page.dart';

Future<void> settle() => Future<void>.delayed(Duration.zero);

void main() {
  group('words', () {
    test('label, tip and error fall back', () {
      final words = Words.fromJson('he', const {
        'dir': 'rtl',
        'labels': {'open': 'Open draft', 'n': 1},
        'tips': {'open': 'Open', 'only': 'Only'},
        'errors': {'server': 'Broken', 'gmail': 'No'},
      });
      expect(words.direction, TextDirection.rtl);
      expect([words.label('open'), words.tip('open')], ['Open draft', 'Open']);
      expect([words.label('only'), words.label('n')], ['Only', 'n']);
      expect(words.tip('gone'), 'gone');
      expect([words.error('gmail'), words.error('x')], ['No', 'Broken']);
      expect(Words.fromJson('en', 'junk').error('x'), 'x');
      expect(Words.fromJson('en', const {'labels': 3}).label('a'), 'a');
    });

    test('pickLocale', () {
      for (final (all, stored, reads, picked) in [
        (['en', 'pl'], 'pl', ['en'], 'pl'),
        (['en', 'pl'], 'de', ['pl-PL'], 'pl'),
        (['pl', 'en'], null, ['de'], 'en'),
        (['pl'], null, ['de'], 'pl'),
        (<String>[], null, ['de'], 'en'),
      ]) {
        expect(pickLocale(all, stored, reads), picked, reason: '$all $reads');
      }
    });

    test('goes to the next language and remembers it', () async {
      final browser = FakeBrowser();
      final keeper = WordsKeeper(PageServer().client, browser);
      await keeper.load();
      await keeper.loaded;
      expect(keeper.value.tag, 'en');
      expect(browser.said, 'en ltr');
      await keeper.next();
      expect(keeper.value.tag, 'pl');
      expect(browser.said, 'pl ltr');
      expect(browser.stored.values, ['pl']);
      await keeper.next();
      expect(keeper.value.tag, 'en');
      keeper.dispose();
    });

    test('a dead server leaves the keys, and the language stays', () async {
      final server = PageServer()..dead = true;
      final keeper = WordsKeeper(server.client, FakeBrowser());
      await keeper.load();
      await keeper.next();
      expect(keeper.value.label('open'), 'open');
      await keeper.loaded;
      keeper.dispose();
    });

    test('offline, the stored language comes from the cache', () async {
      final browser = FakeBrowser(stored: {'draft-studio.ui-locale': 'pl'});
      final server = PageServer({
        '/api/locales': (_) => http.Response('', 500),
      });
      final keeper = WordsKeeper(server.client, browser);
      await keeper.load();
      expect(keeper.value.tag, 'pl');
      keeper.dispose();
    });

    test('no list of languages: next does nothing', () async {
      final server = PageServer({'/api/locales': (_) => <Object?>[]});
      final keeper = WordsKeeper(server.client, FakeBrowser());
      await keeper.load();
      await keeper.next();
      expect(keeper.value.tag, 'en');
      keeper.dispose();
    });

    test('words that come after dispose are dropped', () async {
      final keeper = WordsKeeper(PageServer().client, FakeBrowser());
      final loading = keeper.load();
      keeper.dispose();
      await loading;
      expect(keeper.value.label('open'), 'open');
    });
  });

  group('live feed', () {
    test('one tab listens and tells the others', () async {
      final locks = <String, Future<void>>{};
      final lines = <String, List<FakeLine>>{};
      final first = FakeBrowser(locks: locks, lines: lines);
      final second = FakeBrowser(locks: locks, lines: lines);
      final one = LiveFeed(first);
      final two = LiveFeed(second);
      final heard = <String>[];
      final ofA = <Null>[];
      two.changes.listen(heard.add);
      one.of('a').listen((_) => ofA.add(null));
      first.served
        ..add(null)
        ..add('{"id": "a"}')
        ..add('{"id": "b"}')
        ..add('{"no": 1}')
        ..add('not json');
      await settle();
      expect(heard, [LiveFeed.any, 'a', 'b']);
      expect(ofA, hasLength(2));
      expect(second.served.hasListener, isFalse);
      await one.close();
      await settle();
      expect(second.served.hasListener, isTrue);
      await two.close();
    });

    test('a tab closed while it waits never listens', () async {
      final locks = <String, Future<void>>{};
      final first = FakeBrowser(locks: locks);
      final second = FakeBrowser(locks: locks);
      final one = LiveFeed(first);
      final two = LiveFeed(second);
      await two.close();
      await one.close();
      await settle();
      expect(second.served.hasListener, isFalse);
    });
  });

  group('build watch', () {
    testWidgets('keeps the edits, then reloads once on a new build', (
      tester,
    ) async {
      final browser = FakeBrowser();
      var build = 'one';
      final client = MockClient(
        (_) async => http.Response(jsonEncode({'build': build}), 200),
      );
      var kept = 0;
      final watch = BuildWatch(client, browser)..keep = () async => kept++;
      await tester.pump(watch.every);
      expect(browser.reloads, 0);
      build = 'two';
      await tester.pump(watch.every);
      await tester.pump(watch.every);
      expect((kept, browser.reloads), (1, 1));
      browser.onNewWorker();
      await tester.pump();
      expect(browser.reloads, 1);
      watch.close();
    });

    testWidgets('a new worker reloads; a dead server does not', (tester) async {
      final browser = FakeBrowser();
      final server = PageServer()..dead = true;
      final watch = BuildWatch(server.client, browser);
      await watch.look();
      expect(browser.reloads, 0);
      browser.onNewWorker();
      await tester.pump();
      expect(browser.reloads, 1);
      watch.close();
    });
  });

  group('router', () {
    const parser = PlaceParser();

    test('reads and writes the addresses', () async {
      for (final (address, draft) in [
        ('/', null),
        ('/d/?id=a', 'a'),
        ('/d?id=a', 'a'),
        ('/d/', ''),
        ('/other', null),
      ]) {
        final place = await parser.parseRouteInformation(
          RouteInformation(uri: Uri.parse(address)),
        );
        expect(place.draft, draft, reason: address);
      }
      Uri written(String? draft) =>
          parser.restoreRouteInformation((draft: draft)).uri;
      expect(written(null), Uri.parse('/'));
      expect(written('a'), Uri.parse('/d/?id=a'));
    });

    test('back leads to the list, and then leaves', () async {
      final router = PlaceRouter((_, _) => const SizedBox());
      var changes = 0;
      router
        ..addListener(() => changes++)
        ..go(null)
        ..go('a');
      expect(router.currentConfiguration.draft, 'a');
      expect(await router.popRoute(), isTrue);
      expect(await router.popRoute(), isFalse);
      expect(changes, 2);
      await router.setNewRoutePath((draft: 'b'));
      expect(router.currentConfiguration.draft, 'b');
      router.dispose();
    });
  });
}
