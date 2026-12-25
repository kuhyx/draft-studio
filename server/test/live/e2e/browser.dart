/// A headless chromium of its own (own profile, port chromium picks), with a
/// proxy that catches every request leaving 127.0.0.1.
library;

import 'dart:async';
import 'dart:io';

import 'package:draft_studio_server/src/capture/browser.dart'
    show chromiumPath, readEndpoint;
import 'package:draft_studio_server/src/capture/cdp.dart';
import 'package:draft_studio_server/src/clock.dart';
import 'package:draft_studio_server/src/group.dart';
import 'package:draft_studio_server/src/json.dart';

import 'build.dart';
import 'tab.dart';

const _timeout = Duration(seconds: 30);

/// One browser: tabs share cookies, storage, locks and channels.
class Browser {
  new _(this._process, this._profile, this._cdp, this._port, this._sink);

  /// Starts chromium and opens its first tab, [page]. A [profile] given is the
  /// caller's: it outlives the browser, so a second start finds its storage.
  static Future<Browser> start({
    int width = 1920,
    int height = 1080,
    bool mobile = false,
    String? profile,
  }) async {
    // A request for another host ends here instead of on the network, the
    // service worker's too.
    final outside = <String>[];
    final sink = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    sink.listen((socket) {
      socket.listen((data) {
        outside.add(String.fromCharCodes(data).split('\r').first);
        socket.destroy();
      }, onError: (_) {});
    });
    final folder = profile ?? scratchDir('ds-e2e-profile-').path;
    // The port file of a killed browser would name a port nobody listens on.
    final old = File('$folder/DevToolsActivePort');
    if (old.existsSync()) old.deleteSync();
    final process = await startGroup([
      chromiumPath(),
      '--headless=new',
      '--remote-debugging-port=0',
      '--user-data-dir=$folder',
      '--window-size=$width,$height',
      '--proxy-server=http://127.0.0.1:${sink.port}',
      '--disable-extensions',
      '--disable-component-update',
      '--disable-background-networking',
      '--disable-sync',
      '--disable-default-apps',
      '--disable-background-timer-throttling',
      '--disable-renderer-backgrounding',
      '--disable-backgrounding-occluded-windows',
      '--no-first-run',
      '--no-default-browser-check',
      '--password-store=basic',
      '--disable-gpu',
      'about:blank',
    ]);
    unawaited(process.stdout.drain<void>());
    unawaited(process.stderr.drain<void>());
    final until = monotonic() + 30;
    var endpoint = readEndpoint(folder);
    while (endpoint == null) {
      if (monotonic() > until) {
        killGroup(process);
        throw StateError('chromium did not start');
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
      endpoint = readEndpoint(folder);
    }
    final cdp = Cdp(
      await connect(endpoint, _timeout),
      deadline: monotonic() + 30,
    );
    final browser = Browser._(
      process,
      profile == null ? folder : null,
      cdp,
      Uri.parse(endpoint).port,
      sink,
    ).._outside = outside;
    final targets = await browser._call('Target.getTargets');
    final first = (targets['targetInfos']! as List<Object?>)
        .cast<Json>()
        .firstWhere((t) => t['type'] == 'page');
    browser.page = await browser._attach(first['targetId']! as String);
    await browser.page.call('Emulation.setDeviceMetricsOverride', {
      'width': width,
      'height': height,
      'deviceScaleFactor': 1,
      'mobile': mobile,
    });
    if (mobile) {
      await browser.page.call('Emulation.setTouchEmulationEnabled', {
        'enabled': true,
        'maxTouchPoints': 5,
      });
    }
    return browser;
  }

  final Process _process;

  /// Its profile folder, unless that is the caller's.
  final String? _profile;
  final Cdp _cdp;
  final int _port;
  final ServerSocket _sink;
  late final List<String> _outside;

  /// The first tab.
  late final Tab page;

  /// The open tabs.
  final List<Tab> tabs = [];

  Future<Json> _call(String method, [Json params = const {}]) {
    _cdp.deadline = monotonic() + 30;
    return _cdp.call(method, params: params);
  }

  Future<Tab> _attach(String target) async {
    final wire = await connect(
      'ws://127.0.0.1:$_port/devtools/page/$target',
      _timeout,
    );
    final tab = Tab(Cdp(wire, deadline: monotonic() + 30), target);
    await tab.setUp();
    tabs.add(tab);
    return tab;
  }

  /// Another tab of this browser.
  Future<Tab> newTab() async {
    final made = await _call('Target.createTarget', {'url': 'about:blank'});
    return await _attach(made['targetId']! as String);
  }

  /// The process that runs [tab]: the renderer that spent a second busy in it.
  Future<int> rendererOf(Tab tab) async {
    Future<Map<int, num>> spent() async {
      final info = await _call('SystemInfo.getProcessInfo');
      return {
        for (final one in (info['processInfo']! as List<Object?>).cast<Json>())
          if (one['type'] == 'renderer')
            (one['id']! as num).toInt(): one['cpuTime']! as num,
      };
    }

    final before = await spent();
    await tab.js('for (const end = Date.now() + 1000; Date.now() < end;);');
    final busy = [
      for (final MapEntry(:key, :value) in (await spent()).entries)
        if (value - (before[key] ?? 0) > 0.5) key,
    ];
    return busy.single;
  }

  /// Closes one tab; the browser stays.
  Future<void> closeTab(Tab tab) async {
    tabs.remove(tab);
    tab.cdp.close();
    await _call('Target.closeTarget', {'targetId': tab.target});
  }

  /// Uncaught exceptions and console errors of every open tab.
  List<String> get errors => [for (final tab in tabs) ...tab.errors];

  /// Requests that tried to leave 127.0.0.1, seen by a tab or by the proxy.
  Future<List<String>> foreign() async => [
    for (final tab in tabs) ...await tab.foreign(),
    ..._outside,
  ];

  /// Kills chromium and everything it started, and deletes its own profile.
  Future<void> close() async {
    for (final tab in tabs) {
      tab.cdp.close();
    }
    _cdp.close();
    killGroup(_process);
    await _process.exitCode;
    await _sink.close();
    if (_profile == null) return;
    final dir = Directory(_profile);
    // Helpers may still be writing for a moment after the kill.
    for (var i = 0; i < 20 && dir.existsSync(); i++) {
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
  }
}
