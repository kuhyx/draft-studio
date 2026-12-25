// The pure half of a partial grant; the service half is in service_test.dart.
import 'package:draft_studio_server/src/capture/partial.dart';
import 'package:draft_studio_server/src/capture/spec.dart' hide parse;
import 'package:draft_studio_server/src/capture/volatile.dart';
import 'package:draft_studio_server/src/errors.dart';
import 'package:test/test.dart';

const Request post = ('POST', 'https://a/1');
const Request chat = ('POST', 'https://b/2');
const Request preChat = ('OPTIONS', 'https://b/2');
const Request prePost = ('OPTIONS', 'https://a/1');
const Request form = ('SUBMIT', 'https://a/f');
const Request earlier = ('GET', 'https://a/early');

void main() {
  test('parse reads the picked pairs, or all of them', () {
    expect(parse(null), isNull);
    expect(parse(<String, Object?>{}), isNull);
    expect(parse({'allow': null}), isNull);
    expect(
      parse({
        'allow': [
          ['post', 'https://a/1'],
        ],
      }),
      [post],
    );
  });

  test('a malformed allow is refused', () {
    for (final body in <Object>[
      <Object>[],
      'x',
      {'allow': <Object>[]},
      {'allow': 'POST'},
      {
        'allow': [
          ['POST'],
        ],
      },
      {
        'allow': [
          ['POST', 1],
        ],
      },
      {
        'allow': [7],
      },
    ]) {
      expect(() => parse(body), throwsA(isA<BadAllow>()), reason: '$body');
    }
  });

  test('a write takes its preflight along, a submit and OPTIONS do not', () {
    expect(withTwins([post, form, preChat]), [post, form, preChat, prePost]);
  });

  test('distinct keeps the first place and the first announced write', () {
    final (rows, marks) = distinct(
      [
        post,
        ['POST', 'https://b/2'],
        post,
        post,
      ],
      [null, null, 'w', 'later'],
    );
    expect(rows, [post, chat]);
    expect(marks, ['w', null]);
    expect(() => distinct([post], []), throwsA(isA<ValueError>()));
  });

  test('a pair is a two item list or a record', () {
    expect(pairsOf([post]), [post]);
    expect(() => pairOf('POST x'), throwsA(isA<ValueError>()));
  });

  test('split allows the picked pairs and denies the rest', () {
    final (grant, denial) = split(
      {
        'step': 1,
        'allow': {
          'click': true,
          'requests': [
            ['GET', 'https://a/early'],
            ['POST', 'https://a/1'],
            ['POST', 'https://a/1'],
            ['POST', 'https://b/2'],
          ],
        },
        'blocked': [
          ['POST', 'https://a/1'],
          ['POST', 'https://b/2'],
        ],
      },
      [post],
    );
    // Every repeat the click sent, the preflight, and the earlier grants.
    expect(
      grant,
      const Grant(1, click: true, requests: [earlier, post, post, prePost]),
    );
    expect(denial, const Denial(1, click: false, requests: [chat, preChat]));
  });

  test('split refuses a pair the card did not block', () {
    final rec = {
      'step': 0,
      'allow': {
        'click': false,
        'requests': [
          ['POST', 'https://a/1'],
        ],
      },
    };
    expect(() => split(rec, [chat]), throwsA(isA<NotBlocked>()));
    // A record without `blocked` blocked all it allows; nothing is left over.
    final (grant, denial) = split(rec, [post]);
    expect(grant.click, isFalse);
    expect(denial, isNull);
  });
}
