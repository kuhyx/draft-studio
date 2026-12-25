/// Several labelled marks on one shot: parsed and round-tripped.
library;

import 'package:draft_studio_server/src/capture/marks.dart';
import 'package:draft_studio_server/src/capture/spec.dart';
import 'package:test/test.dart';

const marks = <Object?>[
  <String, Object?>{'at': 'Edytuj profil', 'label': '1'},
  <String, Object?>{
    'at': <String, Object?>{'text': 'Zdjęcia', 'within': 'Menu'},
    'label': '2 tutaj',
    'shape': 'circle',
  },
  'Zapisz',
];

Spec shot(Object? highlight) => parse({
  'url': 'https://www.example/firma',
  'name': 'n',
  'steps': [
    {
      'shot': {'name': 'profil', 'highlight': highlight},
    },
  ],
});

void main() {
  test('marks parse and round trip', () {
    final step = shot(marks).steps.first;
    expect(step.marks, const [
      Mark(Aim(text: 'Edytuj profil'), label: '1'),
      Mark(
        Aim(text: 'Zdjęcia', within: 'Menu'),
        label: '2 tutaj',
        shape: 'circle',
      ),
      Mark(Aim(text: 'Zapisz')),
    ]);
    expect(step.marks.first.hashCode, step.marks.first.hashCode);
    expect('${step.marks.first}', contains('Edytuj'));
    expect(step.aim, const Aim(text: 'Edytuj profil'));
    expect((step.toJson()['shot']! as Map)['highlight'], marks);
    expect(parse(shot(marks).toJson()), shot(marks));
  });

  test('one plain highlight stays the old step', () {
    for (final raw in <Object?>[
      'Zapisz',
      ['Zapisz'],
      {'at': 'Zapisz'},
    ]) {
      final step = shot(raw).steps.first;
      expect(step.aim, const Aim(text: 'Zapisz'));
      expect(step.marks, isEmpty);
      expect((step.toJson()['shot']! as Map)['highlight'], 'Zapisz');
    }
    final one = shot({'at': 'Zapisz', 'shape': 'circle'}).steps.first;
    expect((one.toJson()['shot']! as Map)['highlight'], {
      'at': 'Zapisz',
      'shape': 'circle',
    });
    expect(marksJson(const []), isNull);
    expect(parseMarks(null, 'x'), isEmpty);
  });

  test('bad marks are named', () {
    for (final raw in <Object?>[
      <Object?>[],
      List.filled(maxMarks + 1, 'Zapisz'),
      {'at': 'Zapisz', 'shape': 'arrow'},
      {'at': 'Zapisz', 'shape': null},
      {'at': 'Zapisz', 'label': ' '},
      {'at': 'Zapisz', 'label': 'x' * 41},
      {'at': 'Zapisz', 'label': 1},
      {'at': 'Zapisz', 'colour': 'blue'},
      [
        {'at': ''},
      ],
    ]) {
      expect(
        () => parseMarks(raw, 'step-3'),
        throwsA(isA<SpecError>().having((e) => e.detail, 'detail', 'step-3')),
        reason: '$raw',
      );
    }
  });
}
