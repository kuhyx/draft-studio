import 'package:draft_studio_server/src/keepimg.dart';
import 'package:draft_studio_server/src/shotreq.dart';
import 'package:test/test.dart';

const _oldA = '![Twoje usługi](assets/krok3.png)';
const _oldB = '![Domeny](assets/krok4.png)';
const _newA = '![nowy](assets/new-1.png)';
const _span = '1. Zaloguj się\n\n$_oldA\n\n2. Otwórz domeny\n\n$_oldB';

/// The text a release would deliver (markers swapped, restored images in).
String _final(
  String answer,
  Map<String, String> done, {
  String span = _span,
  String instruction = 'popraw',
}) {
  final (text, extra) = restore(answer, [span], instruction, done);
  return substitute(text, {...done, ...extra}).$1;
}

void main() {
  final marked =
      '1. Zaloguj się do panelu\n\n${marker('s1')}\n\n'
      '2. Otwórz Domeny\n\n${marker('s2')}';

  test('old images stay when every new shot is missing', () {
    expect(
      _final(marked, {}),
      '1. Zaloguj się do panelu\n\n$_oldA\n\n2. Otwórz Domeny\n\n$_oldB',
    );
  });

  test('an old image goes when its new shot exists', () {
    expect(
      _final(marked, {'s1': _newA}),
      '1. Zaloguj się do panelu\n\n$_newA\n\n2. Otwórz Domeny\n\n$_oldB',
    );
  });

  test('both replaced leaves no old image', () {
    final out = _final('1. A\n\n${marker('s1')}\n\n2. B\n\n${marker('s2')}', {
      's1': _newA,
      's2': '![x](assets/new-2.png)',
    });
    expect(out, isNot(contains('krok')));
    expect(out, allOf(contains('new-1'), contains('new-2')));
  });

  test('an old image without any marker is put back after its hunk', () {
    final out = _final('1. Zaloguj się do panelu\n\n2. Otwórz Domeny', {});
    expect(out, allOf(contains(_oldA), contains(_oldB)));
    expect(out, isNot(contains('\n\n\n')));
    expect(out, startsWith('1. Zaloguj się do panelu'));
  });

  test('an image pure deletion is put back in place', () {
    expect(
      _final('Intro\n\nOutro', {}, span: 'Intro\n\n$_oldA\n\nOutro'),
      'Intro\n\n$_oldA\n\nOutro',
    );
  });

  test('an image the answer kept is not doubled', () {
    const answer = _span;
    expect(_final(answer, {}), answer);
  });

  test('an image moved elsewhere counts as kept', () {
    const answer = '$_oldB\n\n$_oldA\n\n1. Zaloguj się';
    expect(_final(answer, {}), answer);
  });

  test('the instruction may ask for removal', () {
    const answer = '1. Zaloguj się\n\n2. Otwórz domeny';
    for (final instruction in [
      'usuń zrzuty ekranu',
      'Remove the screenshots',
      'delete the second image',
      'skasuj zdjęcie',
      'usun obrazek',
    ]) {
      expect(
        _final(answer, {}, instruction: instruction),
        answer,
        reason: instruction,
      );
    }
    for (final instruction in [
      'remove the filler words',
      'usuń zbędne słowa',
      'make it shorter',
    ]) {
      expect(
        _final(answer, {}, instruction: instruction),
        contains(_oldA),
        reason: instruction,
      );
    }
  });

  test('alt text is not the identity, only the target', () {
    const answer =
        '1. Zaloguj się\n\n![inny opis](assets/krok3.png)\n\n'
        '2. Otwórz domeny\n\n$_oldB';
    expect(_final(answer, {}), answer);
  });

  test('images of a previous replacement count too', () {
    const previous = 'Step\n\n![p](assets/prev.png)';
    final (text, extra) = restore('Step rewritten', [_span, previous], 'x', {});
    expect(
      substitute(text, extra).$1,
      allOf(
        contains('assets/prev.png'),
        contains('assets/krok3.png'),
        contains('assets/krok4.png'),
      ),
    );
  });

  test('one old image is restored once across baselines', () {
    final (text, extra) = restore('Rewritten', [_span, '$_span '], 'x', {});
    expect('krok3.png'.allMatches(substitute(text, extra).$1), hasLength(1));
  });

  test('no old images changes nothing', () {
    final answer = 'Hello\n\n${marker('s1')}';
    final (text, extra) = restore(answer, ['Hello'], 'x', {});
    expect(text, answer);
    expect(extra, isEmpty);
  });

  test('inline images in a text line are not tracked', () {
    final (text, extra) = restore(
      'short',
      ['see ![i](assets/a.png) here'],
      'x',
      {},
    );
    expect(text, 'short');
    expect(extra, isEmpty);
  });

  test('a leftover old image gets no extra blank', () {
    final out = _final('Intro\n', {}, span: 'Intro\n\n$_oldA\n');
    expect(out, contains(_oldA));
    expect(out, isNot(contains('\n\n\n')));
  });
}
