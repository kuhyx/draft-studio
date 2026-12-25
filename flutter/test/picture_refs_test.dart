import 'package:draft_studio/src/picture_refs.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('tells every place that names a picture, with its line end', () {
    const text = 'a ![one](assets/a.png) b\n![](assets/a.png)';
    expect(pictureRefs(text), [
      (name: 'a.png', alt: 'one', lineEnd: text.indexOf('\n')),
      (name: 'a.png', alt: '', lineEnd: text.length),
    ]);
    expect(pictureRefs('![x](https://host/a.png)'), isEmpty);
  });
}
