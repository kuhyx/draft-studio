import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the list and the draft address serve the same page', () {
    final page = File('web/index.html').readAsStringSync();
    expect(File('web/d/index.html').readAsStringSync(), page);
    // Else the semantics boxes slide off the paint under <html dir="rtl">.
    expect(page, contains('flutter-view { direction: ltr; }'));
  });
}
