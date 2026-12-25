/// Python's `difflib.SequenceMatcher` with `autojunk` off: the stored drafts
/// were mapped with it, so the port cuts a change at the same places.
library;

/// A changed region: `old[oldStart, oldEnd)` became `new[newStart, newEnd)`.
typedef Edit = ({int oldStart, int oldEnd, int newStart, int newEnd});

typedef _Block = ({int a, int b, int size});

/// The regions where [a] and [b] differ, left to right.
List<Edit> edits(List<int> a, List<int> b) {
  final places = <int, List<int>>{};
  for (final (at, item) in b.indexed) {
    (places[item] ??= []).add(at);
  }
  final blocks = <_Block>[];
  final queue = [(0, a.length, 0, b.length)];
  while (queue.isNotEmpty) {
    final (aLow, aHigh, bLow, bHigh) = queue.removeLast();
    final hit = _longest(a, b, places, aLow, aHigh, bLow, bHigh);
    if (hit.size == 0) continue;
    blocks.add(hit);
    queue
      ..add((aLow, hit.a, bLow, hit.b))
      ..add((hit.a + hit.size, aHigh, hit.b + hit.size, bHigh));
  }
  blocks
    ..sort((x, y) => x.a.compareTo(y.a))
    ..add((a: a.length, b: b.length, size: 0));
  final out = <Edit>[];
  var (i, j) = (0, 0);
  for (final block in blocks) {
    if (i < block.a || j < block.b) {
      out.add((oldStart: i, oldEnd: block.a, newStart: j, newEnd: block.b));
    }
    (i, j) = (block.a + block.size, block.b + block.size);
  }
  return out;
}

/// The longest equal run inside the window; the earliest one in `a`, then in
/// `b`, when several are as long.
_Block _longest(
  List<int> a,
  List<int> b,
  Map<int, List<int>> places,
  int aLow,
  int aHigh,
  int bLow,
  int bHigh,
) {
  var best = (a: aLow, b: bLow, size: 0);
  var ending = <int, int>{};
  for (var i = aLow; i < aHigh; i++) {
    final next = <int, int>{};
    for (final j in places[a[i]] ?? const <int>[]) {
      if (j < bLow) continue;
      if (j >= bHigh) break;
      final size = next[j] = (ending[j - 1] ?? 0) + 1;
      if (size > best.size) {
        best = (a: i - size + 1, b: j - size + 1, size: size);
      }
    }
    ending = next;
  }
  return best;
}
