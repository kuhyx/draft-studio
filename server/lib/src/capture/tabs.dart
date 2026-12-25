/// Which tab a capture drives, and keeping it the only tab open.
///
/// Chromium starts with an about:blank tab, and a click may open more
/// (window.open, target=_blank). In a how-to the next step usually happens on
/// the page that just opened, so a click that was not refused follows the
/// newest tab it opened (page.dart decides when). After every settle all other
/// tabs are closed and the driven one is brought to the front: a background tab
/// is hidden, requestAnimationFrame stops, and the highlight (which waits two
/// frames) would hang until the capture timeout. Every tab was armed when it
/// attached (arm.dart: guarded fetch, page script), so a followed tab obeys the
/// same rules as the first one.
library;

import 'package:draft_studio_server/src/capture/cdp.dart';
import 'package:draft_studio_server/src/capture/device.dart';

/// Every attached page tab (targetId to flattened session) and the one being
/// driven.
class Tabs {
  /// No tab yet.
  new(this.cdp);

  /// The DevTools session.
  final Cdp cdp;

  /// Attach order: the last one is the newest.
  final Map<String, String> pages = {};

  /// The driven tab's target id.
  String target = '';

  /// The driven tab's session id.
  String session = '';

  /// The session tab while a fresh (logged-out) tab is driven.
  final Set<String> keep = {};

  /// The screen every tab gets (device.dart).
  Device device = desktop;

  /// A page tab attached (paused, already armed by the caller).
  void attached(String target, String session) => pages[target] = session;

  /// A tab went away (closed itself, or we closed it): never follow or close
  /// it again.
  void detached(String session) =>
      pages.removeWhere((_, tab) => tab == session);

  /// The newest tab that attached after [before] was taken, if any.
  String? openedSince(Set<String> before) =>
      pages.keys.where((t) => !before.contains(t)).lastOrNull;

  /// Drive [next] from now on, at the capture's device.
  Future<void> follow(String next) async {
    final tab = pages[next]!;
    target = next;
    session = tab;
    await cdp.call('Page.enable', session: tab);
    await dress(cdp, tab, device, wait: true);
  }

  /// Every tab from now on, and the driven one at once, gets [next].
  Future<void> emulate(Device next) async {
    device = next;
    await dress(cdp, session, next, wait: true);
  }

  /// Close every tab but the driven one (and [keep]) and bring it to the front.
  ///
  /// The closed tabs were guarded while they lived; only the driven tab is
  /// shot.
  Future<void> closeOthers() async {
    final others = [
      for (final t in pages.keys)
        if (t != target && !keep.contains(t)) t,
    ];
    for (final other in others) {
      pages.remove(other);
      // Fire and forget: it may have closed itself.
      cdp.send('Target.closeTarget', params: {'targetId': other});
    }
    if (others.isNotEmpty) {
      await cdp.call('Page.bringToFront', session: session);
    }
  }
}
