import 'package:draft_studio_server/src/links.dart';
import 'package:test/test.dart';

const _stored = {'panel-1a2b3c4d5e6f.png', 'logo-0a1b2c3d4e5f.jpg'};

// The incident: draft studio's own Claude linked screenshots nobody had
// uploaded.
const _incident =
    'Kliknij Panel:\n\n![Panel cyber_Folks]'
    '(assets/TODO-cyberfolks-01-panel-logowania.png)\n';

void main() {
  test('the incident link is missing', () {
    expect(missingAssets(_incident, _stored), [
      'TODO-cyberfolks-01-panel-logowania.png',
    ]);
  });

  test('stored images are not missing', () {
    const text =
        '![](assets/panel-1a2b3c4d5e6f.png)\n'
        '![logo](assets/logo-0a1b2c3d4e5f.jpg)';
    expect(missingAssets(text, _stored), isEmpty);
    expect(inventedImages(text, _stored), isEmpty);
  });

  test('all link forms count', () {
    const text =
        '[see](assets/a.png) ![b](./assets/b.png) ![c](<assets/c.png>) '
        '![d](assets/d.png "title") ![e](assets/../meta.json) ![f](assets/)';
    expect(missingAssets(text, _stored), [
      'a.png',
      'b.png',
      'c.png',
      'd.png',
      '../meta.json',
      '',
    ]);
  });

  test('repeats are reported once, in order', () {
    const text = '![](assets/z.png) ![](assets/y.png) ![](assets/z.png)';
    expect(missingAssets(text, _stored), ['z.png', 'y.png']);
  });

  test('plain text and other links are not asset links', () {
    const text =
        'assets/x.png is a path. [site](https://example.com/assets/x.png) '
        '![r](https://e.com/r.png)';
    expect(missingAssets(text, _stored), isEmpty);
  });

  test('inventedImages also flags images outside assets', () {
    const text =
        '![shot](screenshot.png) ![r](https://e.com/r.png) '
        '[doc](assets/doc.png) ![ok](assets/panel-1a2b3c4d5e6f.png) '
        '![shot](screenshot.png)';
    expect(inventedImages(text, _stored), [
      'doc.png',
      'screenshot.png',
      'https://e.com/r.png',
    ]);
  });
}
