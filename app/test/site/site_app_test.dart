import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:design_system/testing.dart';
import 'package:draft_studio_app/src/browser.dart';
import 'package:draft_studio_app/src/site/chatbot_dialog.dart';
import 'package:draft_studio_app/src/site/site_app.dart';
import 'package:draft_studio_app/src/site/site_browser.dart';
import 'package:draft_studio_app/src/site/site_store.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../support/fake_browser.dart';

void main() {
  test('writes reach this tab and the others', () async {
    final lines = <String, List<FakeLine>>{};
    final mine = SiteBrowser(FakeBrowser(lines: lines));
    final other = SiteBrowser(FakeBrowser(lines: lines));
    final heard = <String?>[];
    final there = <String?>[];
    final a = mine.events('/api/events').listen(heard.add);
    final b = other.events('/api/events').listen(there.add);
    await pumpEventQueue();
    mine.changed('x');
    await pumpEventQueue();
    expect(heard, [null, '{"id":"x"}']);
    expect(there, [null, '{"id":"x"}']);
    await a.cancel();
    await b.cancel();
  });

  test('everything else is the real browser', () async {
    final fake = FakeBrowser()..build = 'b';
    final browser = SiteBrowser(fake)..startWorker('/sw.js', () {});
    expect(browser.origin, fake.origin);
    expect(browser.build, 'b');
    expect(browser.languages, ['en-GB']);
    expect(browser.localTime(DateTime.utc(1970)), 'local 0');
    expect(browser.write('k', 'v'), isTrue);
    expect(browser.read('k'), 'v');
    expect(await browser.keepCopy('d', 'tab', '{}'), isTrue);
    expect(await browser.copies('d'), ['{}']);
    browser
      ..mark('ready', '1')
      ..reload()
      ..tellCursor()
      ..download('a', 'b', Uint8List(0));
    expect(fake.marks['ready'], '1');
    expect(fake.reloads, 1);
    expect(fake.downloads, hasLength(1));
    expect(browser.leaving, isA<Stream<void>>());
    expect(browser.files, isA<Stream<IncomingFiles>>());
    expect(browser.line('l'), isA<TabLine>());
    expect(browser.shown, isA<Stream<void>>());
    fake.hidden = true;
    expect(browser.hidden, isTrue);
    browser.language('he', isRtl: true);
    expect(fake.said, 'he rtl');
    expect(browser.clips, isNull);
    browser.clips = null;
    expect(fake.clips, isNull);
    await browser.whileHeld('h', () async {
      expect(await browser.heldLocks(), {'h'});
    });
  });

  test('a draft id is 12 hex digits', () {
    expect(newDraftId(), matches(RegExp(r'^[0-9a-f]{12}$')));
  });

  testWidgets('the chatbot dialog copies, pastes and applies', (tester) async {
    String? clipboard;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard = (call.arguments as Map)['text'] as String;
        }
        if (call.method == 'Clipboard.getData') return {'text': clipboard};
        return null;
      },
    );
    final printed = <String>[];
    final app = siteApp(
      browser: FakeBrowser(),
      store: MemoryStore(),
      files: MockClient(
        (r) async =>
            http.Response.bytes(File('../${r.url}').readAsBytesSync(), 200),
      ),
      digest: (_) async => '',
      printPage: (title, _) async => printed.add(title),
    );
    await tester.pumpWidget(app);
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }

    Future<http.Response> post(String path, Object body) =>
        app.client.post(Uri.parse(path), body: jsonEncode(body));
    const sample = '/api/drafts/5a3b1e000001';

    Finder button(String id) => find.bySemanticsIdentifier(id);
    Future<void> tap(String id) async {
      await tester.tap(button(id));
      await tester.pump();
    }

    final handle = tester.ensureSemantics();
    final ask = post('$sample/ask', {
      'text': 'ab',
      'from': 0,
      'to': 1,
      'question': 'q',
    });
    await tester.pumpAndSettle();
    expect(find.byType(ChatbotDialog), findsOneWidget);
    await expectWcagAaa(tester);

    await tap('copyPrompt');
    expect(clipboard, contains('JSON schema'));
    await tester.pump(const Duration(seconds: 2));
    await tap('copyPrompt');

    await tap('applyReply');
    expect(
      find.text(
        'This is not the expected reply. Paste the whole '
        'answer of the chatbot.',
      ),
      findsOneWidget,
    );
    clipboard = '{"answer": "Yes"}';
    await tap('pasteReply');
    await tap('applyReply');
    await tester.pumpAndSettle();
    expect(jsonDecode((await ask).body), containsPair('answer', 'Yes'));

    final closed = post('$sample/brief', {'brief': 'b'});
    await tester.pumpAndSettle();
    await tap('cancel');
    await tester.pumpAndSettle();
    expect(jsonDecode((await closed).body), {'error': 'cancelled'});

    final state = jsonDecode((await app.client.get(Uri.parse(sample))).body);
    await post('$sample/approve', {'text': (state as Map)['text']});
    unawaited(app.printPdf!('5a3b1e000001'));
    await tester.pumpAndSettle();
    expect(printed, ['Sample: the garden meetup']);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
    handle.dispose();
  });
}
