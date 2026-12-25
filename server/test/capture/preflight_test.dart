/// The one OPTIONS request that may pass: a CORS preflight for a read.
library;

import 'package:draft_studio_server/src/capture/preflight.dart';
import 'package:test/test.dart';

void main() {
  test('only an announced read passes', () {
    const name = 'Access-Control-Request-Method';
    expect(isReadPreflight('OPTIONS', {name: ' get '}), isTrue);
    expect(isReadPreflight('OPTIONS', {name.toLowerCase(): 'HEAD'}), isTrue);
    expect(isReadPreflight('OPTIONS', {name: 'POST'}), isFalse);
    expect(isReadPreflight('OPTIONS', {name: 'GET, POST'}), isFalse);
    expect(isReadPreflight('OPTIONS', {name: '\ufeffGET'}), isFalse);
    expect(isReadPreflight('OPTIONS', {}), isFalse);
    expect(isReadPreflight('POST', {name: 'GET'}), isFalse);
    expect(announced({name: 'delete'}), 'DELETE');
    expect(announced({name: ' '}), isNull);
  });
}
