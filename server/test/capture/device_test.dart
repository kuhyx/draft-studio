/// `"device": "phone"`: parsed and put on a tab; desktop unchanged.
library;

import 'package:draft_studio_server/src/capture/device.dart';
import 'package:draft_studio_server/src/capture/spec.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:test/test.dart';

import '../support/capture_fakes.dart';

Spec spec([Json extra = const {}]) => parse({
  'url': 'https://www.example/',
  'name': 'n',
  'steps': [
    {
      'shot': {'name': 'home'},
    },
  ],
  ...extra,
});

void main() {
  test('the device parses, round trips and defaults to desktop', () {
    expect(spec().device, 'desktop');
    expect(spec().toJson(), isNot(contains('device')));
    final onPhone = spec({'device': 'phone'});
    expect(onPhone.toJson()['device'], 'phone');
    expect(parse(onPhone.toJson()), onPhone);
    for (final bad in <Object?>['tablet', 3, null]) {
      expect(
        () => spec({'device': bad}),
        throwsA(isA<SpecError>().having((e) => e.detail, 'detail', 'device')),
      );
    }
  });

  test('the phone is put on a tab, by calls or by sends', () async {
    for (final wait in [true, false]) {
      final cdp = FakeCdp();
      await dress(cdp, 'main', phone, wait: wait);
      expect(cdp.sent, [
        [
          'Emulation.setDeviceMetricsOverride',
          'main',
          {'width': 390, 'height': 844, 'deviceScaleFactor': 3, 'mobile': true},
        ],
        [
          'Emulation.setTouchEmulationEnabled',
          'main',
          {'enabled': true, 'maxTouchPoints': 5},
        ],
        [
          'Emulation.setUserAgentOverride',
          'main',
          {'userAgent': iphoneUa, 'platform': 'iPhone'},
        ],
      ]);
    }
  });

  test('desktop keeps the agent but for its headless mark', () async {
    expect(desktopFor({}), same(desktop));
    expect(desktopFor({'userAgent': 'Chrome/1'}), same(desktop));
    final own = desktopFor({'userAgent': 'x HeadlessChrome/1 y'});
    expect((own.width, own.height, own.scale), (1280, 800, 2));
    expect(own.agent, 'x Chrome/1 y');
    final cdp = FakeCdp();
    await dress(cdp, 's', own, wait: true);
    expect(cdp.methods(), [
      'Emulation.setDeviceMetricsOverride',
      'Emulation.setUserAgentOverride',
    ]);
    expect(cdp.sent.last[2], {'userAgent': 'x Chrome/1 y'});
    expect(devices.keys, ['desktop', 'phone']);
  });
}
