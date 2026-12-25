import 'dart:math';

import 'package:draft_studio/src/whatsapp.dart';
import 'package:flutter_test/flutter_test.dart';

/// A part of a real guide, with other names.
const guide = '''
# Instrukcja dla Pani Ewy: adres, hosting i Google

## 1. Odnowienie adresu strony (PILNE)

**Termin: adres przyklad.pl wygasa 28.12.2026.**

1. Proszę otworzyć https://panel.example.com (panel firmy).
2. Proszę kliknąć „Domeny”.
   ![Karta w panelu: przycisk „ODNÓW”](docs-guide/01-domeny.png)
3. Proszę wybrać okres odnowienia (najlepiej 1 rok).

> Cześć Jan, mam prośbę w sprawie hostingu.
>
> (Jeśli zwracacie się do siebie na „Pan/Pani”.)

### 3a. Znalezienie profilu
- Proszę wpisać *nazwę gabinetu* i dotknąć ~~drugiego~~ pierwszego wyniku.
- Więcej: [Google](https://a.b/x) i [https://a.b](https://a.b).

![](assets/zrzut.png)

Kod `ABC__1` z wiadomości.''';

const guideInWhatsapp = '''
*Instrukcja dla Pani Ewy: adres, hosting i Google*

*1. Odnowienie adresu strony (PILNE)*

*Termin: adres przyklad.pl wygasa 28.12.2026.*

1. Proszę otworzyć https://panel.example.com (panel firmy).
2. Proszę kliknąć „Domeny”.
3. Proszę wybrać okres odnowienia (najlepiej 1 rok).

> Cześć Jan, mam prośbę w sprawie hostingu.
>
> (Jeśli zwracacie się do siebie na „Pan/Pani”.)

*3a. Znalezienie profilu*
- Proszę wpisać _nazwę gabinetu_ i dotknąć ~drugiego~ pierwszego wyniku.
- Więcej: Google (https://a.b/x) i https://a.b.

Kod ```ABC_1``` z wiadomości.''';

void main() {
  test('changes a whole guide', () {
    expect(toWhatsapp(guide), guideInWhatsapp);
  });

  for (final (markdown, whatsapp) in [
    ('**b** __b__ *i* _i_ ~~s~~', '*b* *b* _i_ _i_ ~s~'),
    ('**bold _it_ x**', '*bold _it_ x*'),
    ('a `x` b', 'a ```x``` b'),
    ('a `` b', 'a  b'),
    ('[t](u "title")', 't (u)'),
    ('[](https://a.b)', 'https://a.b'),
    ('# Title #', '*Title*'),
    ('###### **Deep**', '*Deep*'),
    ('#tag', 'tag'),
    ('# **\nx', '\nx'),
    ('#\nx', '\nx'),
    ('* a\n+ b\n  - c\n10. d', '- a\n+ b\n  - c\n10. d'),
    ('>quote\n> > ## inner', '> quote\n> > *inner*'),
    ('```js\nlet a = *b*\n```\nafter', '```\nlet a = *b*\n```\nafter'),
    ('```\nopen to the end', '```\nopen to the end\n```'),
    ('a\n\n![x](y.png)\n\nb', 'a\n\nb'),
    ('see ![x](y.png) here', 'see here'),
    ('![x](y.png)\n\nb', 'b'),
    ('a\n\n![x](y.png)', 'a'),
    ('![x](y.png)', ''),
    ('[![x](y.png)](https://h)', 'https://h'),
    ('***\n_ _ _', '---\n---'),
    ('a ** b __ c ~~ d', 'a * b _ c ~ d'),
    ('!![x', '[x'),
    ('***x***', '*_x_*'),
    ('****x**', '*x*'),
    ('\u{E000} **x**', '\u{E000} *x*'),
  ]) {
    test('changes ${markdown.replaceAll('\n', r'\n')}', () {
      expect(toWhatsapp(markdown), whatsapp);
    });
  }

  test('leaves no raw marks, whatever comes', () {
    final random = Random(7);
    const signs = '*_~`#>[]!() \n-1.ab';
    for (var round = 0; round < 3000; round++) {
      final markdown = [
        for (var i = random.nextInt(24); i > 0; i--)
          signs[random.nextInt(signs.length)],
      ].join();
      final out = toWhatsapp(markdown);
      expect(
        RegExp(r'\*\*|__|~~|!\[|^#|\n{3}', multiLine: true).hasMatch(out),
        isFalse,
        reason: markdown,
      );
    }
  });
}
