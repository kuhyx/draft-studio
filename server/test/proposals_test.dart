import 'package:draft_studio_server/src/errors.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/proposals.dart' as pr;
import 'package:test/test.dart';

import 'support/temp.dart';

Json _prop(int id, int from, int to, [String replacement = 'x', int rev = 1]) =>
    {'id': id, 'from': from, 'to': to, 'replacement': replacement, 'rev': rev};

Json _data(List<Json> items, {int seq = 9}) => {
  'seq': seq,
  'list': items,
  'gone': <String, Object?>{},
};

List<Object?> _ids(Json data) => [for (final q in pr.listOf(data)) q['id']];

({Json data, String outcome, int? id}) _add(
  Json data, {
  int from = 0,
  int to = 5,
  String replacement = 'new',
  List<int> revises = const [],
  String span = 'old..',
  List<String> missing = const [],
}) => pr.add(
  data,
  from,
  to,
  replacement,
  revises: revises,
  span: span,
  missing: missing,
);

void main() {
  test('the file round-trips and has a default', () {
    final dir = tempDir();
    expect(pr.read(dir), pr.empty());
    final saved = _data([_prop(1, 0, 3)]);
    pr.write(dir, saved);
    expect(pr.read(dir), saved);
    expect(pr.view(saved), {
      'proposals': saved['list'],
      'gone': <String, Object?>{},
    });
  });

  test('a landing job is noted, the newest ones kept', () {
    var data = pr.empty();
    for (var i = 0; i < 60; i++) {
      data = pr.mark(data, 'j$i');
    }
    expect(data['landed'], [for (var i = 10; i < 60; i++) 'j$i']);
  });

  test('UTF-16 positions count astral characters twice', () {
    const text = 'a😀b';
    expect(pr.cut(text, 1, 3), '😀');
    expect(pr.cut(text, 3, 4), 'b');
    expect(pr.cut(text, 0, 99), text);
    expect(pr.cut(text, -1, 2), 'a😀'); // inside the pair moves behind it
    expect(pr.replaceSpan(text, 1, 3, '-'), 'a-b');
  });

  test('changes are the regions that differ', () {
    expect(pr.changes('same', 'same'), isEmpty);
    expect(pr.changes('abc def ghi', 'abc XY ghi'), [
      (from: 4, to: 7, delta: -1),
    ]);
    expect(pr.changes('a b c', 'a X c Y'), [
      (from: 2, to: 3, delta: 0),
      (from: 5, to: 5, delta: 2),
    ]);
    expect(pr.changes('a12345b', 'a67890b', limit: 4), [
      (from: 1, to: 6, delta: 0),
    ]);
  });

  test('shift moves untouched spans and refuses touched ones', () {
    final regions = pr.changes('0123456789', '01AB23456789');
    expect(pr.shift(regions, 4, 6), (6, 8));
    expect(pr.shift(regions, 0, 1), (0, 1));
    expect(pr.shift(regions, 0, 2), isNull); // a change at the edge touches
    expect(pr.shift(regions, 1, 5), isNull);
  });

  test('remap drops touched proposals, records why and shifts the rest', () {
    final out = pr.remap(
      _data([_prop(1, 0, 14), _prop(2, 26, 31)]),
      'Warm and short greetings. Second line.',
      'WaXrm and short greetings. Second line is longer.',
    );
    expect(_ids(out), [2]);
    expect(out['gone'], {'1': 'stale'});
    expect(pr.listOf(out).single, containsPair('from', 27));
    expect(pr.listOf(out).single, containsPair('to', 32));
    final same = _data([_prop(1, 0, 3)]);
    expect(pr.remap(same, 'same', 'same'), same);
  });

  test('gone keeps the last fifty', () {
    final many = <String, Object?>{
      'seq': 1,
      'list': [_prop(99, 0, 1)],
      'gone': <String, Object?>{for (var i = 0; i < 60; i++) '$i': 'stale'},
    };
    final out = pr.rejected(many, _prop(99, 0, 1), null, 't');
    final gone = out['gone']! as Json;
    expect(gone, hasLength(pr.keep));
    expect(gone['99'], 'rejected');
  });

  test('add lands a proposal with a fresh id, sorted by position', () {
    final out = _add(_data([_prop(1, 20, 30)], seq: 2));
    expect((out.outcome, out.id, out.data['seq']), ('ok', 2, 3));
    expect(_ids(out.data), [2, 1]);
  });

  test('the missing shots are kept only when there are any', () {
    final start = _add(_data([_prop(1, 20, 30)], seq: 2), missing: ['b']);
    expect(pr.listOf(start.data).first['missing'], ['b']);
    expect(pr.listOf(start.data).last, isNot(contains('missing')));
    final revised = _add(start.data, replacement: 'newer', revises: [2]);
    expect(pr.listOf(revised.data).first, isNot(contains('missing')));
  });

  test('add refuses an overlap and a revision of a vanished proposal', () {
    final start = _data([_prop(1, 0, 10)]);
    expect(_add(start, from: 5, to: 15, span: 's'), (
      data: start,
      outcome: 'overlap',
      id: null,
    ));
    expect(_add(start, to: 10, revises: [7], span: 's'), (
      data: start,
      outcome: 'gone',
      id: null,
    ));
  });

  test('add revises in place, keeping the id and bumping rev', () {
    final out = _add(
      _data([_prop(1, 0, 4, 'x', 3), _prop(2, 6, 9)]),
      to: 9,
      replacement: 'union',
      revises: [1, 2],
      span: '012345678',
    );
    expect((out.outcome, out.id, out.data['seq']), ('ok', 1, 9));
    expect(out.data['list'], [_prop(1, 0, 9, 'union', 4)]);
  });

  test('an answer equal to the text retires what it revised', () {
    final out = _add(
      _data([_prop(1, 0, 4)]),
      to: 4,
      replacement: 'same',
      revises: [1],
      span: 'same',
    );
    expect((out.outcome, out.id), ('ok', null));
    expect(out.data['list'], isEmpty);
  });

  test('find checks the rev', () {
    final start = _data([_prop(1, 0, 4, 'x', 2)]);
    expect(pr.find(start, 1, null)['id'], 1);
    expect(pr.find(start, 1, 2)['id'], 1);
    expect(() => pr.find(start, 1, 1), throwsA(isA<pr.StaleProposal>()));
    expect(() => pr.find(start, 5, null), throwsA(isA<pr.NoProposal>()));
  });

  test('accepted whole removes it and moves the later ones', () {
    final one = _prop(1, 0, 4, 'longer text');
    final start = _data([_prop(0, 0, 0), one, _prop(2, 10, 12)]);
    final out = pr.accepted(start, one, 'longer text');
    expect(
      [for (final q in pr.listOf(out)) (q['id'], q['from'], q['to'])],
      [(0, 0, 0), (2, 17, 19)],
    );
    expect(out['gone'], {'1': 'accepted'});
  });

  test('accepted partly keeps it for the rest', () {
    final one = _prop(1, 0, 4, 'a b c');
    final out = pr.accepted(_data([one]), one, 'a b4');
    expect(out['list'], [_prop(1, 0, 4, 'a b c', 2)]);
    expect(out['gone'], isEmpty);
  });

  test('rejected whole or down to the hunks kept', () {
    final one = _prop(1, 0, 4, 'a b c');
    final start = _data([one, _prop(2, 6, 9)]);
    final whole = pr.rejected(start, one, null, 'xxxx');
    expect(_ids(whole), [2]);
    expect(whole['gone'], {'1': 'rejected'});
    final partly = pr.rejected(start, one, 'a b4', 'xxxx');
    expect(pr.listOf(partly).first, _prop(1, 0, 4, 'a b4', 2));
    expect(pr.listOf(partly).last, pr.listOf(start).last);
    // Nothing of it is left to propose.
    expect(_ids(pr.rejected(start, one, 'xxxx', 'xxxx')), [2]);
  });

  test('a redo drops proposals and an undo revives them', () {
    final start = _data([_prop(1, 0, 4), _prop(2, 6, 9)]);
    expect(pr.dropped(start, <Object?>[]), same(start));
    final out = pr.dropped(start, <Object?>[1]);
    expect(_ids(out), [2]);
    expect(out['gone'], {'1': 'rejected'});
    for (final bad in <Object?>[
      'x',
      ['x'],
    ]) {
      expect(() => pr.dropped(start, bad), throwsA(isA<ValueError>()));
    }
    const text = '0123456789';
    final back = pr.revived(out, [
      {
        ..._prop(1, 0, 4),
        'missing': ['b', 3],
      },
    ], text);
    expect(_ids(back), [1, 2]);
    expect(pr.listOf(back).first['rev'], 2);
    expect(pr.listOf(back).first['missing'], ['b']);
    expect(back['gone'], isEmpty);
    // Not gone, out of the text, or held by another one: left alone.
    for (final item in [_prop(5, 0, 4), _prop(1, 0, 40), _prop(1, 7, 8)]) {
      expect(pr.revived(out, [item], text), same(out), reason: '$item');
    }
    expect(() => pr.revived(out, 'x', text), throwsA(isA<ValueError>()));
    expect(() => pr.revived(out, [1], text), throwsA(isA<ValueError>()));
  });

  test("Claude's ranges after an accept", () {
    for (final (ranges, start, end, size, want) in [
      (
        <List<int>>[],
        2,
        5,
        3,
        [
          [2, 5],
        ],
      ),
      (
        [
          [0, 2],
        ],
        2,
        5,
        3,
        [
          [0, 5],
        ],
      ), // touching ranges merge
      // The replaced tail goes, the new text is Claude's.
      (
        [
          [0, 4],
        ],
        2,
        5,
        1,
        [
          [0, 3],
        ],
      ),
      (
        [
          [3, 9],
        ],
        2,
        5,
        0,
        [
          [2, 6],
        ],
      ), // an empty replacement only cuts
      (
        [
          [0, 10],
        ],
        2,
        5,
        3,
        [
          [0, 10],
        ],
      ),
      (
        [
          [7, 9],
        ],
        2,
        5,
        1,
        [
          [2, 3],
          [5, 7],
        ],
      ),
    ]) {
      expect(
        pr.claudeAfter(ranges, start, end, size),
        want,
        reason: '$ranges $start $end $size',
      );
    }
  });
}
