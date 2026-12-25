@Tags(['live'])
library;

import 'dart:io';

import 'env.dart';

void main() {
  final env = useEnv();

  test('the page opens, says ready and stays on 127.0.0.1', () async {
    final Env(:b, :base, :browser) = env();
    await b.goto('$base/');
    expect(await b.js('document.title'), 'draft studio');
    expect(await browser.foreign(), isEmpty);
    expect(b.requests.where((u) => u.endsWith('/main.dart.js')), isNotEmpty);
    expect(await b.js('window.__e2e.all().length > 0'), isTrue);
    final byName = await b.find('New mail draft', role: 'button');
    expect(await b.find('#newMail', role: 'button'), byName);
  });

  test('a request for another host is caught', () async {
    final other = await Browser.start();
    addTearDown(other.close);
    await other.page.goto('${env().base}/');
    await other.page.js(
      "fetch('http://example.invalid/x').then(() => 1, () => 0)",
    );
    final seen = await other.foreign();
    expect(seen, contains('http://example.invalid/x'));
    expect(seen, contains(startsWith('GET http://example.invalid/x')));
  });

  test('tabs share storage, another browser does not', () async {
    final Env(:b, :base, :browser) = env();
    await b.js("localStorage.setItem('e2e', 'here')");
    final tab = await browser.newTab();
    addTearDown(() => browser.closeTab(tab));
    await tab.goto('$base/');
    expect(await tab.js("localStorage.getItem('e2e')"), 'here');
    final other = await Browser.start();
    addTearDown(other.close);
    await other.page.goto('$base/');
    expect(await other.page.js("localStorage.getItem('e2e')"), isNull);
    await b.front();
  });

  test('phone size, touch and dark mode', () async {
    final b = env().b;
    await b.viewport(390, 844, mobile: true);
    await b.dark();
    await b.wait('innerWidth === 390');
    expect(await b.js('navigator.maxTouchPoints'), 5);
    expect(
      await b.js("matchMedia('(prefers-color-scheme: dark)').matches"),
      isTrue,
    );
    await b.viewport(1920, 1080);
    await b.dark(on: false);
    await b.wait('innerWidth === 1920');
    expect(
      await b.js("matchMedia('(prefers-color-scheme: dark)').matches"),
      isFalse,
    );
  });

  test('a killed server comes back with the drafts', () async {
    final Env(:b, :server) = env();
    final made = await server.post('/api/drafts', {'kind': 'mail'});
    final id = (made! as Map<String, Object?>)['id']! as String;
    await server.stop();
    await expectLater(server.get('/version'), throwsA(isA<SocketException>()));
    await server.start();
    expect(await server.get('/api/drafts/$id'), isA<Map<String, Object?>>());
    await b.reload();
    // What the stop itself caused: the event stream and the poll failed.
    b.errors.clear();
  });
}
