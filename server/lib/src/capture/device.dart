/// The screen a capture runs on: the desktop of before, or a phone (kuhy,
/// 2026-12-04).
///
/// A how-to for a reader on an iPhone needs the page as her phone shows it: the
/// mobile layout (narrow viewport, touch, an iPhone user agent, so a site that
/// sniffs it serves its phone page) at the iPhone's pixel ratio. A spec's
/// `"device": "phone"` picks it; every page tab gets it when it attaches,
/// before it runs anything, and again when it is followed.
library;

import 'package:draft_studio_server/src/capture/cdp.dart';
import 'package:draft_studio_server/src/json.dart';

/// The user agent of the phone.
const iphoneUa =
    'Mozilla/5.0 (iPhone; CPU iPhone OS 18_1 like Mac OS X) '
    'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.1 Mobile/15E148 '
    'Safari/604.1';

/// What chromium calls itself when it has no window.
const headless = 'HeadlessChrome/';

/// A viewport in CSS px, its pixel ratio, and (a phone) touch plus a user
/// agent.
final class Device {
  /// A screen of [width] x [height] at [scale].
  const new(
    this.width,
    this.height,
    this.scale, {
    this.mobile = false,
    this.agent,
    this.platform = '',
  });

  /// CSS px.
  final int width;

  /// CSS px.
  final int height;

  /// The pixel ratio.
  final int scale;

  /// A phone: mobile layout and touch.
  final bool mobile;

  /// The user agent, or chromium's own.
  final String? agent;

  /// The platform the agent claims.
  final String platform;
}

/// 1280x800 CSS px at scale 2, a 2560x1600 PNG. The PDF export scales a
/// screenshot down to the A4 text width; on a phone kuhy's reader zooms in, and
/// at scale 1 the panel's 12-14 px labels blur into unreadable smears.
const desktop = Device(1280, 800, 2);

/// An iPhone 13/14 (390x844 at 3), a 1170x2532 PNG.
const phone = Device(
  390,
  844,
  3,
  mobile: true,
  agent: iphoneUa,
  platform: 'iPhone',
);

/// The screens a spec may name.
const Map<String, Device> devices = {'desktop': desktop, 'phone': phone};

/// [desktop] with chromium's own agent (`Browser.getVersion`) minus its
/// headless mark.
///
/// kuhy, 2026-12-04: panoramafirm.pl's bot wall (Anubis) refuses an agent
/// naming HeadlessChrome, so the shot of its page failed with `no-target`. The
/// agent is chromium's own, only "HeadlessChrome/" reads "Chrome/"; the guard
/// is unchanged (reads only).
Device desktopFor(Json version) {
  final agent = '${version['userAgent'] ?? ''}';
  if (!agent.contains(headless)) return desktop;
  return Device(
    desktop.width,
    desktop.height,
    desktop.scale,
    agent: agent.replaceAll(headless, 'Chrome/'),
  );
}

/// Put [device] on the tab of [session]; [wait]: answered calls, else sends (a
/// paused new tab).
Future<void> dress(
  Cdp cdp,
  String session,
  Device device, {
  required bool wait,
}) async {
  Future<void> send(String method, Json params) async {
    if (wait) {
      await cdp.call(method, session: session, params: params);
    } else {
      cdp.send(method, session: session, params: params);
    }
  }

  await send('Emulation.setDeviceMetricsOverride', {
    'width': device.width,
    'height': device.height,
    'deviceScaleFactor': device.scale,
    'mobile': device.mobile,
  });
  if (device.mobile) {
    await send('Emulation.setTouchEmulationEnabled', {
      'enabled': true,
      'maxTouchPoints': 5,
    });
  }
  final agent = device.agent;
  if (agent != null && agent.isNotEmpty) {
    await send('Emulation.setUserAgentOverride', {
      'userAgent': agent,
      if (device.platform.isNotEmpty) 'platform': device.platform,
    });
  }
}
