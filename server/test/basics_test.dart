import 'dart:io';

import 'package:draft_studio_server/src/atomic.dart';
import 'package:draft_studio_server/src/clock.dart';
import 'package:draft_studio_server/src/env.dart';
import 'package:draft_studio_server/src/errors.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/log.dart';
import 'package:draft_studio_server/src/mail.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/temp.dart';

void main() {
  test('a write replaces the file and leaves no temp file', () {
    final dir = tempDir();
    final path = p.join(dir, 'f.json');
    writeText(path, 'old');
    writeText(path, 'new', sync: true);
    expect(File(path).readAsStringSync(), 'new');
    expect(Directory(dir).listSync(), hasLength(1));
  });

  test("JSON is written the way Python's json wrote it", () {
    final value = {
      'a': 1,
      'b': [
        1,
        2.5,
        {'ł': null},
      ],
      'c': <Object?>[],
    };
    expect(encode(value), '{"a": 1, "b": [1, 2.5, {"ł": null}], "c": []}');
    expect(encodePretty({'a': 1}), '{\n "a": 1\n}');
    final path = p.join(tempDir(), 'v.json');
    expect(readJson(path), isNull);
    writeJson(path, value);
    expect(readJson(path), value);
    expect(jsonObject('{"a": 1}'), {'a': 1});
    expect(() => jsonObject('[1]'), throwsFormatException);
    expect(() => jsonObject('{'), throwsFormatException);
  });

  test('an empty variable counts as unset', () {
    ownEnvironment();
    environment['X_DS'] = '';
    expect(getenv('X_DS'), isNull);
    environment['X_DS'] = 'y';
    expect(getenv('X_DS'), 'y');
    expect(getenv('X_DS_UNSET'), isNull);
  });

  test('time and ids', () {
    expect(now(), greaterThan(1.7e9));
    final first = monotonic();
    expect(monotonic(), greaterThanOrEqualTo(first));
    expect(tokenHex(6), matches(r'^[0-9a-f]{12}$'));
    expect(tokenHex(6), isNot(tokenHex(6)));
  });

  test('errors print as their message', () {
    expect('${const ValueError('v')}', 'v');
    expect('${const KeyError('k')}', 'k');
    expect('${const RuntimeError('r')}', 'r');
    expect('${const GmailError('g')}', 'g');
    expect(const MailError('too-large').code, 'too-large');
    expect(log.name, 'draft_studio');
  });

  test('a mail payload leaves the empty fields out', () {
    expect(
      const Mail(to: [], subject: '', text: '', html: '').payload(),
      isEmpty,
    );
    const mail = Mail(
      to: ['a@b.c'],
      subject: 's',
      text: 't',
      html: 'h',
      attachments: [
        {'content': 'x'},
      ],
    );
    expect(mail.payload(), {
      'to': ['a@b.c'],
      'subject': 's',
      'body': 't',
      'htmlBody': 'h',
      'attachments': [
        {'content': 'x'},
      ],
    });
  });
}
