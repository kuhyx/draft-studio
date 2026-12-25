/// Opening the capture tab and arming every target chromium attaches, before it
/// runs anything.
///
/// Fetch.enable pauses each request of an armed target for the guard
/// (guard.dart). Fail closed: a target whose requests cannot be intercepted
/// fails the capture ([Unguarded], `unguarded-target`) instead of running
/// unwatched, and a page tab is registered (so it can be followed and shot)
/// only once it is armed. One shape has no Fetch domain of its own: a
/// dedicated worker ("worker" target: Fetch.enable answers "'Fetch.enable'
/// wasn't found"). Its requests, nested workers' and blob: workers' included,
/// go through the frame that started it and are paused by that frame's Fetch
/// (tests/capture_live/test_capture_worker_live.py: also a click's worker
/// write, asked, granted once, denied never sent). So a worker skips
/// Fetch.enable only when it attached under a frame armed here; any other
/// worker, and every other type, must enable it.
library;

import 'package:draft_studio_server/src/capture/cdp.dart';
import 'package:draft_studio_server/src/capture/device.dart';
import 'package:draft_studio_server/src/capture/errors.dart';
import 'package:draft_studio_server/src/capture/guard.dart';
import 'package:draft_studio_server/src/capture/page.dart';
import 'package:draft_studio_server/src/capture/script.dart';
import 'package:draft_studio_server/src/capture/tabs.dart';
import 'package:draft_studio_server/src/json.dart';

/// The target types that hold a document.
const frames = ['page', 'iframe'];

const Json _everything = {
  'patterns': [
    {'urlPattern': '*', 'requestStage': 'Request'},
  ],
};

const Json _autoAttach = {
  'autoAttach': true,
  'waitForDebuggerOnStart': true,
  'flatten': true,
};

/// Interception on a newly attached (paused) target, then let it run.
///
/// [underFrame]: it attached under a page or iframe session that was armed.
/// Pages and frames also auto-attach their own children (cross-site frames run
/// in their own process and are not covered by the parent's Fetch.enable).
Future<void> arm(
  Cdp cdp,
  String session,
  String kind, {
  required bool underFrame,
}) async {
  cdp.send('Network.enable', session: session);
  if (!(kind == 'worker' && underFrame)) {
    cdp.send(
      'Network.setBypassServiceWorker',
      session: session,
      params: {'bypass': true},
    );
    try {
      await cdp.call('Fetch.enable', session: session, params: _everything);
    } on ChromiumFailed catch (e) {
      throw Unguarded(kind, '${e.extra['detail']}');
    }
  }
  if (frames.contains(kind)) {
    cdp.send(
      'Page.addScriptToEvaluateOnNewDocument',
      session: session,
      params: {'source': script},
    );
    await cdp.call(
      'Target.setAutoAttach',
      session: session,
      params: _autoAttach,
    );
  }
  cdp.send('Runtime.runIfWaitingForDebugger', session: session);
}

/// Auto-attach (paused) to every target, open our tab, set its viewport.
Future<BrowserPage> openPage(Cdp cdp, double Function() clock) async {
  final guard = Guard(cdp, clock);
  final tabs = Tabs(cdp)
    // No "HeadlessChrome" in the agent (device.dart).
    ..device = desktopFor(await cdp.call('Browser.getVersion'));
  final sessions = <String, String>{};
  final armed = <Object?>{}; // sessions of armed pages and iframes

  cdp
    ..on('Target.attachedToTarget', (message) async {
      final params = message['params']! as Json;
      final info = params['targetInfo']! as Json;
      final session = params['sessionId']! as String;
      final kind = info['type']! as String;
      final target = info['targetId']! as String;
      // Its first document already loads at the capture's device.
      if (kind == 'page') await dress(cdp, session, tabs.device, wait: false);
      await arm(
        cdp,
        session,
        kind,
        underFrame: armed.contains(message['sessionId']),
      );
      sessions[target] = session;
      if (frames.contains(kind)) armed.add(session);
      if (kind == 'page') tabs.attached(target, session);
    })
    ..on('Target.detachedFromTarget', (message) {
      final session = (message['params']! as Json)['sessionId']! as String;
      armed.remove(session);
      tabs.detached(session);
      guard.forget(session);
    });
  // Browser-wide as well: it still holds what a tab sends after its own session
  // is gone.
  await cdp.call('Fetch.enable', params: _everything);
  await cdp.call('Target.setAutoAttach', params: _autoAttach);
  final created = await cdp.call(
    'Target.createTarget',
    params: {'url': 'about:blank'},
  );
  final target = created['targetId']! as String;
  while (!sessions.containsKey(target)) {
    await cdp.pump(const Duration(milliseconds: 50));
  }
  await tabs.follow(target);
  return BrowserPage(cdp, tabs, guard, clock);
}
