import 'package:draft_studio/src/models.dart';
import 'package:flutter_test/flutter_test.dart';

Json state(Json meta, Json more) => {
  'meta': {
    'id': 'a',
    'version': 1,
    'to': '',
    'subject': '',
    'lang': '',
    'phase': 'written',
    'brief': '',
    'intake': <Object?>[],
    'asks': <Object?>[],
    ...meta,
  },
  'text': '',
  'claude': <Object?>[],
  'approved': false,
  'proposals': <Object?>[],
  ...more,
};

void main() {
  test('kind, authors and the proposals that are gone', () {
    final read = DraftState.fromJson(
      state(
        {'kind': 'text', 'toAuthor': 'you', 'subjectAuthor': 'claude'},
        {
          'gone': {'3': 'stale', '4': 'accepted', 'x': 'stale', '5': 1},
        },
      ),
    );
    expect(read.kind, 'text');
    expect(read.toAuthor, 'you');
    expect(read.subjectAuthor, 'claude');
    expect(read.gone, {3: 'stale', 4: 'accepted'});
  });

  test('a state without them still reads', () {
    final read = DraftState.fromJson(state({}, {}));
    expect(read.kind, '');
    expect(read.toAuthor, '');
    expect(read.subjectAuthor, '');
    expect(read.gone, isEmpty);
  });
}
