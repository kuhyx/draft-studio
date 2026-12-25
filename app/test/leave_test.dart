import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_browser.dart';
import 'support/page.dart';

void main() {
  testWidgets('a tab that hides draws once more, one in sight does not', (
    tester,
  ) async {
    final browser = FakeBrowser();
    await pumpPage(tester, browser: browser, server: PageServer());
    var frames = 0;
    SchedulerBinding.instance.addPostFrameCallback((_) => frames++);
    browser.leave.add(null);
    await tester.idle();
    expect(frames, 0);
    browser
      ..hidden = true
      ..leave.add(null);
    await tester.idle();
    expect(frames, 1);
  });
}
