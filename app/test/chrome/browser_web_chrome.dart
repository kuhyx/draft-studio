// The two files only a browser can run: `flutter test --platform chrome
// test/chrome/browser_web_chrome.dart`. Not named _test: the VM run would
// load it.
@TestOn('browser')
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:draft_studio_app/main.dart' as page;
import 'package:draft_studio_app/src/app.dart';
import 'package:draft_studio_app/src/browser.dart';
import 'package:draft_studio_app/src/browser_web.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web/web.dart' as web;

void main() {
  final browser = WebBrowser();

  test('the page knows where it came from and what the user reads', () {
    expect(browser.origin.host, isNotEmpty);
    // The page of `flutter run` has this meta already; the test page does not.
    web.document.querySelector('meta[name="build"]')?.remove();
    expect(browser.build, '');
    final meta = web.HTMLMetaElement()
      ..name = 'build'
      ..content = 'b1';
    web.document.head!.append(meta);
    expect(browser.build, 'b1');
    meta.remove();
    expect(browser.languages, isNotEmpty);
    expect(browser.localTime(DateTime(2026, 12, 25)), contains('2026'));
  });

  test('the store keeps, lists and removes; marks go on the body', () {
    expect(browser.write('t/a', 'x'), isTrue);
    expect(browser.read('t/a'), 'x');
    expect(browser.write('t/a', null), isTrue);
    expect(browser.read('t/a'), isNull);
    // Far past any quota.
    expect(browser.write('t/big', 'x' * (20 * 1024 * 1024)), isFalse);
    browser.mark('t', 'v');
    expect(web.document.body!.getAttribute('data-t'), 'v');
    browser.mark('t', null);
    expect(web.document.body!.hasAttribute('data-t'), isFalse);
  });

  test('copies are kept by draft and tab, and go in one step', () async {
    String copy(String draft, String owner) =>
        '{"id":"$draft","owner":"$owner","at":1,"copy":"x"}';
    for (final (draft, owner) in [('t1', 'a'), ('t1', 'b'), ('t2', 'c')]) {
      expect(await browser.keepCopy(draft, owner, copy(draft, owner)), isTrue);
    }
    expect(await browser.copies('t1'), [copy('t1', 'a'), copy('t1', 'b')]);
    await browser.keepCopy('t1', 'b', copy('t1', 'b'), drop: ['a']);
    expect(await browser.copies('t1'), [copy('t1', 'b')]);
    // Without its key a record is refused, and nothing goes either.
    expect(await browser.keepCopy('t1', 'd', '{}', drop: ['b']), isFalse);
    expect(await browser.copies('t1'), [copy('t1', 'b')]);
    await browser.keepCopy('t1', 'b', null);
    await browser.keepCopy('t2', 'c', null);
    expect(await browser.copies('t1'), isEmpty);
    expect(await browser.copies('t2'), isEmpty);
  });

  test('a database that will not open keeps nothing and says so', () async {
    // A version newer than the one asked for: the browser refuses the open.
    final real = web.window.indexedDB;
    final made = real.open('t-newer', 2);
    final isMade = Completer<void>();
    void done(web.Event _) {
      (made.result! as web.IDBDatabase).close();
      isMade.complete();
    }

    made.onsuccess = done.toJS;
    await isMade.future;
    web.IDBOpenDBRequest older(JSString name, JSNumber version) =>
        real.open('t-newer', 1);
    (globalContext['Object']! as JSObject).callMethod<JSAny?>(
      'defineProperty'.toJS,
      web.window,
      'indexedDB'.toJS,
      {
        'value': JSObject()..['open'] = older.toJS,
        'configurable': true,
      }.jsify(),
    );
    addTearDown(() {
      (web.window as JSObject).delete('indexedDB'.toJS);
      real.deleteDatabase('t-newer');
    });
    final broken = WebBrowser();
    expect(await broken.keepCopy('t1', 'a', '{}'), isFalse);
    expect(await broken.copies('t1'), isEmpty);
  });

  test('a line reaches the other tabs, a lock shows while held', () async {
    final one = browser.line('t-line');
    final other = browser.line('t-line');
    final heard = other.heard.first;
    one.say('hi');
    expect(await heard, 'hi');
    final end = Completer<void>();
    final held = browser.whileHeld('t-lock', () => end.future);
    expect(await browser.heldLocks(), contains('t-lock'));
    end.complete();
    await held;
    expect(await browser.heldLocks(), isNot(contains('t-lock')));
  });

  test('a field that loses the focus tells where its cursor is', () async {
    // The engine reads the cursor on `selectionchange`; Chrome sends its own
    // only with the next frame, which a hidden page never gets.
    browser.leaving;
    final field = web.HTMLInputElement();
    web.document.body!.append(field);
    final order = <String>[];
    void asked(web.Event _) => order.add('cursor');
    void left(web.Event _) => order.add('blur');
    final ask = asked.toJS;
    web.document.addEventListener('selectionchange', ask);
    field
      ..addEventListener('blur', left.toJS)
      ..dispatchEvent(web.Event('blur'))
      ..remove();
    web.document.removeEventListener('selectionchange', ask);
    expect(order, ['cursor', 'blur']);
  });

  test('leaving fires, pasted and dropped pictures arrive', () async {
    final left = browser.leaving.first;
    web.window.dispatchEvent(web.Event('pagehide'));
    await left;

    web.DataTransfer data() => web.DataTransfer()
      ..items.add(
        web.File(
          [
            Uint8List.fromList([1, 2]).toJS,
          ].toJS,
          'a.png',
          web.FilePropertyBag(type: 'image/png'),
        ),
      );
    final got = <IncomingFiles>[];
    final heard = browser.files.listen(got.add);
    web.document.body!
      ..dispatchEvent(
        web.ClipboardEvent(
          'paste',
          web.ClipboardEventInit(clipboardData: data(), bubbles: true),
        ),
      )
      ..dispatchEvent(
        web.DragEvent(
          'dragover',
          web.DragEventInit(bubbles: true, cancelable: true),
        ),
      )
      ..dispatchEvent(
        web.DragEvent(
          'drop',
          web.DragEventInit(
            dataTransfer: data(),
            clientX: 3,
            clientY: 4,
            bubbles: true,
            cancelable: true,
          ),
        ),
      )
      // Text alone is the field's business.
      ..dispatchEvent(
        web.ClipboardEvent(
          'paste',
          web.ClipboardEventInit(
            clipboardData: web.DataTransfer(),
            bubbles: true,
          ),
        ),
      );
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(got, hasLength(2));
    expect(got.first.at, isNull);
    expect(got.first.files.single.bytes, [1, 2]);
    expect(got.last.at, (x: 3.0, y: 4.0));
    await heard.cancel();
  });

  test('the page is asked before the browser copies, cuts or pastes', () {
    final clips = _Clips();
    browser.clips = clips;
    // The text behind the event, and whether the page took it.
    (String, bool) send(String type, web.DataTransfer data) {
      final event = web.ClipboardEvent(
        type,
        web.ClipboardEventInit(
          clipboardData: data,
          bubbles: true,
          cancelable: true,
        ),
      );
      final isLeft = web.document.body!.dispatchEvent(event);
      return (data.getData('text/plain'), !isLeft);
    }

    web.DataTransfer holding(String text) =>
        web.DataTransfer()..setData('text/plain', text);

    expect(send('copy', web.DataTransfer()), ('words', true));
    expect(send('cut', web.DataTransfer()), ('cut words', true));
    expect(send('paste', holding('in')), ('in', true));
    expect(clips.pasted, ['in']);

    clips.isAway = true;
    expect(send('copy', web.DataTransfer()), ('', false));
    expect(send('paste', holding('in')), ('in', false));

    clips.isAway = false;
    // Pictures go to `files`, not to the text.
    final picture = holding('a.png')
      ..items.add(web.File([Uint8List(1).toJS].toJS, 'a.png'));
    final heard = browser.files.listen((_) {});
    addTearDown(heard.cancel);
    // Taken, by `files`, and the text beside it stays out of the draft.
    expect(send('paste', picture), ('a.png', true));
    expect(clips.pasted, ['in']);
    browser.clips = null;
    expect(send('copy', web.DataTransfer()), ('', false));
    expect(send('paste', holding('in')), ('in', false));
  });

  test('a download, a worker that is not there, an event stream', () async {
    browser
      ..download('a.txt', 'text/plain', Uint8List.fromList([1]))
      ..startWorker('/no-such-worker.js', () {});
    web.window.navigator.serviceWorker.dispatchEvent(
      web.Event('controllerchange'),
    );
    final events = browser.events('/no-such-stream').listen((_) {});
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await events.cancel();
  });

  test('an event stream says that it opened, then what it heard', () async {
    final stream = web.Blob(
      ['data: hi\n\n'.toJS].toJS,
      web.BlobPropertyBag(type: 'text/event-stream'),
    );
    final url = web.URL.createObjectURL(stream);
    expect(await browser.events(url).take(2).toList(), [null, 'hi']);
    web.URL.revokeObjectURL(url);
  });

  test('only a page that a worker served hears of a new one', () {
    // A real worker takes this over in server/test/live/e2e/shell_test.dart.
    final asked = <String>[];
    JSPromise<JSAny?> register(JSString path) {
      asked.add(path.toDart);
      return Future<JSAny?>.value().toJS;
    }

    final workers = web.EventTarget()..['register'] = register.toJS;
    (globalContext['Object']! as JSObject).callMethod<JSAny?>(
      'defineProperty'.toJS,
      web.window.navigator,
      'serviceWorker'.toJS,
      {'value': workers, 'configurable': true}.jsify(),
    );
    addTearDown(
      () => (web.window.navigator as JSObject).delete('serviceWorker'.toJS),
    );
    var news = 0;
    void change() => workers.dispatchEvent(web.Event('controllerchange'));

    browser.startWorker('/first.js', () => news++);
    change();
    expect(news, 0);
    workers['controller'] = JSObject();
    browser.startWorker('/second.js', () => news++);
    change();
    expect(news, 1);
    expect(asked, ['/first.js', '/second.js']);
  });

  test('the page asks the browser to load it again', () async {
    final kinds = <String>[];
    void stop(web.Event event) {
      kinds.add(((event as JSObject)['navigationType']! as JSString).toDart);
      // Else the test itself would be gone.
      event.preventDefault();
    }

    final hear = stop.toJS;
    final navigation = web.window['navigation'] as web.EventTarget
      ..addEventListener('navigate', hear);
    browser.reload();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    navigation.removeEventListener('navigate', hear);
    expect(kinds, ['reload']);
  });

  test('the page element carries the language', () {
    browser.language('ar', isRtl: true);
    final root = web.document.documentElement!;
    expect(root.getAttribute('lang'), 'ar');
    expect(root.getAttribute('dir'), 'rtl');
    browser.language('en', isRtl: false);
    expect(root.getAttribute('dir'), 'ltr');
  });

  test('the page says when it is looked at again', () async {
    expect(browser.hidden, isFalse);
    final shown = browser.shown.first;
    web.window.dispatchEvent(web.Event('focus'));
    await shown;
  });

  // Not testWidgets: the page keeps its semantics on for good, which the end
  // check of a widget test refuses.
  test('main starts the page', () async {
    // main() sets path addresses, which wants a base that ends in a slash;
    // the runner's page has none of the app's index.html.
    (web.document.querySelector('base') ??
            web.document.head!.appendChild(web.HTMLBaseElement())
                as web.Element)
        .setAttribute('href', '/');
    page.main();
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(find.byType(DraftStudioApp), findsOneWidget);
  });
}

class _Clips implements TextClips {
  /// The cursor is not in the page's text.
  bool isAway = false;
  final List<String> pasted = [];

  @override
  String? copy({required bool isCut}) =>
      isAway ? null : (isCut ? 'cut words' : 'words');

  @override
  bool paste(String text) {
    if (!isAway) pasted.add(text);
    return !isAway;
  }
}
