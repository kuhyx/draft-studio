/// A logged-out tab for a fresh shot: a new incognito browser context in the
/// same chromium.
///
/// kuhy's guides start at a login page, which the capture profile cannot show
/// without logging him out. Target.createBrowserContext gives an empty context
/// (no cookies, no storage) that is dropped afterwards; the profile's session
/// is never touched. The new tab attaches like any other (arm.dart openPage:
/// paused, Fetch.enable, page script) and is registered only once armed, so it
/// obeys the same rules: reads only, every write failed. While it is driven the
/// session tab is kept open (`Tabs.keep`); afterwards the fresh tab is closed,
/// its context disposed and the session tab driven again.
library;

import 'package:draft_studio_server/src/capture/cdp.dart';
import 'package:draft_studio_server/src/capture/errors.dart';
import 'package:draft_studio_server/src/capture/tabs.dart';

/// Drive a new tab in a new browser context for [body], then go back to the
/// session tab.
Future<T> freshTab<T>(Cdp cdp, Tabs tabs, Future<T> Function() body) async {
  final main = tabs.target;
  final context = (await cdp.call(
    'Target.createBrowserContext',
    params: {'disposeOnDetach': true},
  ))['browserContextId'];
  var back = false;
  final T result;
  try {
    final target =
        (await cdp.call(
              'Target.createTarget',
              params: {'url': 'about:blank', 'browserContextId': context},
            ))['targetId']!
            as String;
    // Armed first: the capture deadline bounds this wait.
    while (!tabs.pages.containsKey(target)) {
      await cdp.pump(const Duration(milliseconds: 50));
    }
    tabs.keep.add(main);
    await tabs.follow(target);
    result = await body();
  } finally {
    tabs.keep.remove(main);
    back = tabs.pages.containsKey(main);
    if (back) {
      await tabs.follow(main);
      await tabs.closeOthers();
    }
    try {
      await cdp.call(
        'Target.disposeBrowserContext',
        params: {'browserContextId': context},
      );
    } on CaptureError {
      // The context goes with the browser anyway.
    }
  }
  // Never go on in the logged-out context as if it were the session.
  if (!back) {
    throw ChromiumFailed('the session tab closed during a fresh shot');
  }
  return result;
}
