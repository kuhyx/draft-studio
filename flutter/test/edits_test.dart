import 'dart:math';

import 'package:draft_studio/src/edits.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('one change', () {
    test('covers what differs, and nothing when the texts are equal', () {
      expect(oneSplice('abc', 'abc'), isNull);
      expect(oneSplice('abc', 'aXc'), const Splice(1, 2, 'X'));
      expect(oneSplice('aa', 'aaa'), const Splice(2, 2, 'a'));
    });

    test('never cuts an emoji in half', () {
      // Both share the first half (😀 😁), then the second half (😀 🐀).
      expect(oneSplice('a😀', 'a😁'), const Splice(1, 3, '😁'));
      final low = String.fromCharCodes([0xD83C, 0xDE00]);
      expect(oneSplice('😀b', '${low}b'), Splice(0, 2, low));
    });

    test('reads well in a failed test', () {
      expect('${const Splice(1, 2, 'x')}', 'Splice(1, 2, "x")');
      expect({const Splice(1, 2, 'x')}, contains(const Splice(1, 2, 'x')));
    });
  });

  group('a diff', () {
    test('keeps the letters both texts share', () {
      expect(diffChars('one two', 'one two'), isEmpty);
      expect(diffChars('abcd', 'aXbcYd'), const [
        Splice(1, 1, 'X'),
        Splice(3, 3, 'Y'),
      ]);
      expect(diffChars('abc', 'ac'), const [Splice(1, 2, '')]);
    });

    test('goes word by word for the owner', () {
      expect(diffWords('same', 'same'), isEmpty);
      expect(diffWords('Ala ma kota.', 'Ala miała żółtego kota!'), const [
        Splice(4, 6, 'miała'),
        Splice(7, 7, 'żółtego '),
        Splice(11, 12, '!'),
      ]);
      expect(diffWords('', 'new'), const [Splice(0, 0, 'new')]);
    });

    test('takes two huge texts as one change', () {
      final old = 'ab' * 1000;
      final now = 'cd' * 1001;
      expect(diffChars(old, now), [Splice(0, 2000, now)]);
    });

    test('always leads from one text to the other', () {
      final random = Random(7);
      String text() => [
        for (var i = 0; i < random.nextInt(12); i++)
          'ab 😀,'.characters(random.nextInt(5)),
      ].join();
      for (var i = 0; i < 500; i++) {
        final old = text();
        final now = text();
        expect(applySplices(old, diffChars(old, now)), now);
        expect(applySplices(old, diffWords(old, now)), now);
      }
    });
  });

  group('a mark on the text', () {
    const change = [Splice(2, 4, 'XYZ'), Splice(6, 6, '!!')];

    test('moves with the text', () {
      expect(mapPos(change, 1, after: true), 1);
      expect(mapPos(change, 2, after: true), 2);
      expect(mapPos(change, 3, after: false), 2);
      expect(mapPos(change, 3, after: true), 5);
      expect(mapPos(change, 4, after: false), 5);
      expect(mapPos(change, 6, after: false), 7);
      expect(mapPos(change, 6, after: true), 9);
      expect(mapPos(change, 8, after: false), 11);
    });

    test('of Claude never covers what the owner typed', () {
      expect(carryRanges(const [(0, 6)], const [Splice(3, 3, 'mine')]), [
        (0, 3),
        (7, 10),
      ]);
      expect(carryRanges(const [(0, 6)], const [Splice(0, 6, 'x')]), isEmpty);
      expect(carryRanges(const [(2, 4)], const [Splice(0, 0, 'ab')]), [(4, 6)]);
      expect(carryRanges(const [(2, 4)], const [Splice(4, 4, 'ab')]), [(2, 4)]);
    });

    test('of a proposal dies when an edit touches it', () {
      expect(carrySpan((3, 5), const [Splice(0, 1, '')]), (2, 4));
      expect(carrySpan((3, 5), const [Splice(8, 8, 'x')]), (3, 5));
      expect(carrySpan((3, 5), const [Splice(5, 5, 'x')]), isNull);
      expect(carrySpan((3, 5), const [Splice(1, 3, 'x')]), isNull);
    });

    test('joins its neighbours', () {
      expect(normalize(const [(4, 6), (0, 2), (2, 3), (5, 5), (0, 1)]), [
        (0, 3),
        (4, 6),
      ]);
    });
  });

  group('two sides that wrote at once', () {
    Tinted join(String base, String mine, String theirs) =>
        merge(base, Tinted(mine, const []), Tinted(theirs, const []));

    test('both keep what they wrote', () {
      expect(
        join('one two', 'one, two', 'one two three').text,
        'one, two three',
      );
      expect(join('ab', 'aXb', 'aYb').text, 'aXYb');
      expect(join('ab', 'aXbQ', 'aXb').text, 'aXbQ');
    });

    test('one that did not write takes the other', () {
      expect(join('ab', 'ab', 'cd').text, 'cd');
      expect(join('ab', 'cd', 'ab').text, 'cd');
      expect(join('ab', 'cd', 'cd').text, 'cd');
    });

    test('a removed stretch is gone, new words in it stay', () {
      expect(join('one 2b six', 'one six', 'one 2b, six').text, 'one ,six');
    });

    test('Claude keeps his colour only on his own words', () {
      final both = merge(
        'aa bb cc',
        const Tinted('aa bb cc mine', [(0, 2)]),
        const Tinted('aa his bb cc', [(0, 6)]),
      );
      expect(both.text, 'aa his bb cc mine');
      expect(both.claude, [(0, 2), (3, 6)]);
    });

    test('no letter is lost, whatever they typed', () {
      final random = Random(11);
      String insertInto(String text, String what) {
        final at = random.nextInt(text.length + 1);
        return text.replaceRange(at, at, what);
      }

      for (var i = 0; i < 300; i++) {
        const base = 'abcdefgh';
        final out = join(
          base,
          insertInto(insertInto(base, '1'), '2'),
          insertInto(insertInto(base, '3'), '4'),
        ).text;
        expect((out.split('')..sort()).join(), '1234abcdefgh');
      }
    });
  });
}

extension on String {
  String characters(int index) => String.fromCharCode(runes.elementAt(index));
}
