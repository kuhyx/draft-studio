import 'package:draft_studio_server/src/links.dart';
import 'package:test/test.dart';

const _stored = {'panel-1a2b3c4d5e6f.png'};
const _fake = '![](assets/TODO-cyberfolks-01-panel.png)';

const _cases = [
  // A line holding only the link goes, with one blank separator.
  ('Alpha 2 beta\n\n$_fake', 'Alpha 2 beta'),
  ('Alpha\n\n$_fake\n\nOmega', 'Alpha\n\nOmega'),
  ('Alpha\n$_fake\nOmega', 'Alpha\nOmega'),
  ('Alpha\n\n$_fake\nOmega', 'Alpha\n\nOmega'),
  ('$_fake\n\nOmega', 'Omega'),
  ('Alpha\n\n$_fake\n', 'Alpha\n'),
  ('Alpha\n\n$_fake\n\n![x](shot.png)\n\nOmega', 'Alpha\n\nOmega'),
  ('  $_fake  ', ''),
  ('- $_fake\n> $_fake\n1. $_fake\nend', 'end'),
  // Inline: the link goes, the spaces close up, the words stay.
  ('Look $_fake here', 'Look here'),
  ('Look $_fake.', 'Look.'),
  ('Look${_fake}here', 'Look here'),
  ('($_fake x)', '(x)'),
  ('  $_fake indented', '  indented'),
  ('Look $_fake', 'Look'),
  ('A\n\nLook $_fake', 'A\n\nLook'),
  ('Look $_fake $_fake twice', 'Look twice'),
  // A plain link to a missing asset keeps its words.
  ('Open [the panel](assets/gone.png) now', 'Open the panel now'),
  ('Open [](assets/gone.png) now', 'Open now'),
  // Every link form counts.
  ('A ![t](<./assets/x.png> "title") B', 'A B'),
  ("A ![t](https://e.com/r.png 'title') B", 'A B'),
  // Nothing to strip: byte-for-byte the same.
  (
    'Hi\n\n![](assets/panel-1a2b3c4d5e6f.png)\n',
    'Hi\n\n![](assets/panel-1a2b3c4d5e6f.png)\n',
  ),
  (
    '[site](https://example.com) and [x](notes.md)',
    '[site](https://example.com) and [x](notes.md)',
  ),
  ('', ''),
];

void main() {
  test('strips only the invented links', () {
    for (final (text, want) in _cases) {
      final (out, stripped) = stripInvented(text, _stored);
      expect(out, want, reason: text);
      expect(inventedImages(out, _stored), isEmpty, reason: text);
      expect(stripped.isNotEmpty, out != text, reason: text);
    }
  });

  test('reports each stripped link in order', () {
    const text =
        'A $_fake B ![s](shot.png) [d](assets/doc.png) '
        '![ok](assets/panel-1a2b3c4d5e6f.png)';
    final (out, stripped) = stripInvented(text, _stored);
    expect(stripped, [_fake, '![s](shot.png)', '[d](assets/doc.png)']);
    expect(out, 'A B d ![ok](assets/panel-1a2b3c4d5e6f.png)');
  });

  test("kuhy's own links survive, even remote or missing", () {
    const kuhy =
        'Logo ![me](https://kuhy.pl/me.png) and '
        '![](assets/typed-by-kuhy.png) [cv](./assets/cv.pdf)';
    const claude =
        'Logo ![Me, smiling](https://kuhy.pl/me.png)\n'
        '![](./assets/typed-by-kuhy.png)\n'
        '[CV](<assets/cv.pdf>)\n![](https://kuhy.pl/other.png)';
    final (out, stripped) = stripInvented(claude, _stored, kuhy: kuhy);
    expect(stripped, ['![](https://kuhy.pl/other.png)']);
    expect(out, claude.substring(0, claude.lastIndexOf('\n')));
  });

  test('an unparsable link fails closed', () {
    // The detector sees an image, the stripper cannot cut it cleanly.
    expect(
      () => stripInvented('A ![a](x.png unclosed', _stored),
      throwsA(
        isA<LinkError>().having((e) => '$e', 'message', contains('x.png')),
      ),
    );
  });
}
