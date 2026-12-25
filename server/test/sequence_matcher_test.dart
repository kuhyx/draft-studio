import 'package:draft_studio_server/src/sequence_matcher.dart';
import 'package:test/test.dart';

void main() {
  List<(int, int, int, int)> diff(String a, String b) => [
    for (final e in edits(a.codeUnits, b.codeUnits))
      (e.oldStart, e.oldEnd, e.newStart, e.newEnd),
  ];

  test("the regions are those Python's SequenceMatcher finds", () {
    expect(diff('abc', 'abc'), isEmpty);
    expect(diff('', ''), isEmpty);
    expect(diff('', 'ab'), [(0, 0, 0, 2)]);
    expect(diff('ab', ''), [(0, 2, 0, 0)]);
    expect(diff('qabxcd', 'abycdf'), [
      (0, 1, 0, 0),
      (3, 4, 2, 3),
      (6, 6, 5, 6),
    ]);
  });
}
