/// Policy: spec validation, the click deny-list, login-page detection.
library;

import 'package:draft_studio_server/src/capture/policy.dart' as policy;
import 'package:draft_studio_server/src/capture/spec.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:test/test.dart';

policy.Target target([Json extra = const {}]) => policy.Target.fromJs({
  'ref': 0,
  'tag': 'button',
  'text': 'Dalej',
  ...extra,
});

void main() {
  test('the deny-list refuses', () {
    for (final label in [
      'Zapłać', 'ZAPŁAĆ teraz', 'Płacę', 'Zamawiam', 'Zamów', 'Kup', //
      'Opłać', 'Usuń', 'Anuluj', 'Zakończ udostępnianie',
      'ZAKOŃCZ UDOSTĘPNIANIE', 'End share', 'End sharing', 'Stop sharing',
      'Wyloguj', 'Potwierdź', 'Pay now', 'Orders', 'Buy', 'Delete', 'Cancel',
      'Remove', 'Confirm', 'Submit', 'Logout', 'Log out', 'Sign out',
      // Look-alikes that fold to the same letters.
      'ＰＡＹ', 'Ⓑⓤⓨ', 'log\u00a0out', 'log\u3000out',
      'log\x1cout', 'log\x85out', 'p\u0301ay', 'Usun\u0327', '① pay',
    ]) {
      final refusal = policy.refusal(target({'text': label}));
      expect(refusal?.reason, 'deny-list', reason: label);
    }
  });

  test('the deny-list reads aria, title and value', () {
    for (final field in ['aria', 'title', 'value']) {
      final refusal = policy.refusal(
        target({'text': '', field: 'Usuń domenę'}),
      );
      expect(refusal?.detail, 'usun');
    }
  });

  test('harmless labels pass', () {
    for (final label in [
      'Dalej', 'Domeny', 'Pliki', 'Ustawienia DNS', 'repayment-free', //
      'Display', 'Border',
    ]) {
      expect(policy.refusal(target({'text': label})), isNull, reason: label);
    }
  });

  test('submit and fields are refused', () {
    const submit = policy.Refusal('submit', 'button');
    final got = policy.refusal(target({'submit': true}));
    expect(got, submit);
    expect(got.hashCode, submit.hashCode);
    expect('$got', contains('submit'));
    expect(
      policy.refusal(target({'tag': 'input', 'field': true})),
      const policy.Refusal('input', 'input'),
    );
  });

  test('an odd flag from the page counts as set', () {
    for (final odd in <Object?>[
      1,
      'no',
      <Object?>[0],
    ]) {
      final got = target({'submit': odd, 'field': odd, 'secret': odd});
      expect((got.submit, got.field, got.secret), (true, true, true));
    }
    for (final none in <Object?>[
      null,
      false,
      0,
      '',
      <Object?>[],
      <String, Object?>{},
    ]) {
      final got = target({'secret': none, 'text': none, 'ref': 2.0});
      expect((got.secret, got.text, got.ref), (false, '', 2));
    }
    expect(target(), target());
    expect(target().hashCode, target().hashCode);
    expect(target(), isNot(target({'aria': 'x'})));
  });

  test('normalize strips diacritics and case', () {
    expect(policy.normalize('  ZAPŁAĆ\n  Ł '), 'zaplac l');
    expect(policy.normalize('Straße Ø Đ ½'), 'strasse o d 1?2');
    // Nothing to do with the deny-list, so it stays as it is.
    expect(policy.normalize('Ω'), 'Ω');
  });

  test('a label in styled letters is read like a plain one', () {
    expect(policy.normalize('𝐃𝐞𝐥𝐞𝐭𝐞 ㎒'), 'delete mhz');
    for (final (label, stem) in [
      ('𝐃𝐞𝐥𝐞𝐭𝐞', 'delete'),
      ('𝐏𝐀𝐘', 'pay'),
      ('𝐃pay', 'pay'),
    ]) {
      expect(
        policy.refusal(policy.Target(ref: 1, tag: 'button', text: label)),
        policy.Refusal('deny-list', stem),
        reason: label,
      );
    }
  });

  test('a login page', () {
    for (final (url, password, login) in [
      ('https://panel.example/login', false, true),
      ('https://panel.example/logowanie?next=/', false, true),
      ('https://panel.example/auth/', false, true),
      ('https://panel.example/domains', true, true),
      ('https://panel.example/domains', false, false),
      ('https://panel.example/blog/login-tips', false, false),
    ]) {
      expect(policy.isLoginPage(url, password), login, reason: url);
    }
  });

  test('isLoginUrl reads the path only', () {
    for (final (url, login) in [
      ('https://panel.cyberfolks.pl/security/login', true),
      ('https://x.example/Logowanie/', true),
      ('https://x.example/auth', true),
      ('https://x.example/login.html', true),
      ('https://x.example/login?next=/a', true),
      ('https://panel.cyberfolks.pl/', false),
      ('https://x.example/dashboard', false),
      ('https://x.example/login/reset-code', false),
      ('https://x.example/?/login', false),
      ('https://x.example/#/login', false),
    ]) {
      expect(policy.isLoginUrl(url), login, reason: url);
    }
  });

  test('origin', () {
    expect(
      policy.origin('https://panel.example:8443/a/b?c'),
      'https://panel.example:8443',
    );
  });

  test('a full and a minimal spec parse', () {
    final spec = parse({
      'url': 'https://panel.example/',
      'steps': [
        {'click': 'Domeny'},
        {'wait': 'Lista domen'},
      ],
      'highlight': 'DNS',
      'name': 'dns-step-1',
    });
    expect(spec.steps, const [
      Step('click', 'Domeny'),
      Step('wait', 'Lista domen'),
    ]);
    expect(spec.highlight, const Aim(text: 'DNS'));
    expect(parse(spec.toJson()), spec);
    final small = parse({'url': 'http://127.0.0.1:1/x', 'name': 'a'});
    expect((small.steps.length, small.highlight), (0, null));
  });

  test('parse rejects', () {
    const x = 'https://x/';
    for (final (body, detail) in <(Object?, String)>[
      (<Object?>[], 'body'),
      ({'url': 'file:///etc/passwd', 'name': 'a'}, 'url'),
      ({'url': 'javascript:alert(1)', 'name': 'a'}, 'url'),
      ({'url': 3, 'name': 'a'}, 'url'),
      ({'url': 'https://[::1', 'name': 'a'}, 'url'),
      ({'url': 'https://', 'name': 'a'}, 'url'),
      ({'url': x, 'name': 'Bad Name'}, 'name'),
      ({'url': x, 'name': 'a\n'}, 'name'),
      ({'url': x}, 'name'),
      ({'url': x, 'name': 'a', 'steps': <String, Object?>{}}, 'steps'),
      ({'url': x, 'name': 'a', 'steps': null}, 'steps'),
      (
        {
          'url': x,
          'name': 'a',
          'steps': [
            {'type': 'x'},
          ],
        },
        'step-0',
      ),
      ({'url': x, 'name': 'a', 'highlight': 4}, 'highlight'),
      (
        {
          'url': x,
          'name': 'a',
          'steps': List.filled(41, <String, Object?>{'click': 'x'}),
        },
        'steps',
      ),
    ]) {
      expect(
        () => parse(body),
        throwsA(isA<SpecError>().having((e) => e.detail, 'detail', detail)),
        reason: '$body',
      );
    }
  });

  // Python's lower() keeps the dot of "İ" and misses this; Dart stops, which
  // is the stricter of the two.
  test('a login path in dotted capitals still counts', () {
    expect(policy.isLoginUrl('https://h/LOG\u0130N'), isTrue);
  });
}
