/// Each failure's status, code and fields.
library;

import 'dart:typed_data';

import 'package:draft_studio_server/src/capture/errors.dart';
import 'package:test/test.dart';

void main() {
  test('statuses, codes and fields', () {
    final all = <(CaptureError, int, String, List<String>)>[
      (CaptureError(), 500, 'capture', []),
      (LoginRequired('o', 'u'), 409, 'login-required', ['origin', 'url']),
      (ProfileBusy(), 409, 'profile-busy', []),
      (NoTarget(null, 't', []), 422, 'no-target', ['step', 'text', 'seen']),
      (Covered('t'), 422, 'covered-target', ['text']),
      (
        Ambiguous(1, 't', 2, []),
        422,
        'ambiguous-target',
        ['step', 'text', 'count', 'seen'],
      ),
      (
        NotTypable(1, 't', 'secret'),
        422,
        'not-typable',
        ['step', 'text', 'why'],
      ),
      (ChromiumFailed('d'), 502, 'chromium-failed', ['detail']),
      (Unguarded('k', 'd'), 502, 'unguarded-target', ['kind', 'detail']),
      (NoChromium(), 503, 'no-chromium', []),
      (CaptureTimeout(), 504, 'timeout', []),
      (Unjournaled('d'), 500, 'unjournaled', ['detail']),
    ];
    for (final (error, status, code, fields) in all) {
      expect((error.status, error.code), (status, code));
      expect(error.extra.keys, fields);
      expect('$error', startsWith(code));
      expect(error.taken, isEmpty);
    }
  });

  test('a refusal announces nothing unless told', () {
    final refused = NeedsPermission(1, 'r', 'd', [('POST', 'u')], Uint8List(0));
    expect((refused.status, refused.code), (409, 'needs-permission'));
    expect(refused.announces, [null]);
    final told = NeedsPermission(
      1,
      'r',
      'd',
      [],
      Uint8List(0),
      announces: ['PUT'],
    );
    expect(told.announces, ['PUT']);
  });
}
