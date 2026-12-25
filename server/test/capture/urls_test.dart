/// `urllib.parse` as Python does it; the expected values are Python 3.15's.
library;

import 'package:draft_studio_server/src/capture/urls.dart';
import 'package:draft_studio_server/src/errors.dart';
import 'package:test/test.dart';

void main() {
  test('urlsplit keeps the netloc as written', () {
    final url = urlsplit(' \x01HtTp://U@Ex.COM:8\t0/a\n?q#f');
    expect(
      (url.scheme, url.netloc, url.path, url.query, url.fragment),
      ('http', 'U@Ex.COM:80', '/a', 'q', 'f'),
    );
    expect(hostname(url), 'ex.com');
    expect(urlsplit('1http://x').scheme, '');
    expect(urlsplit('a b:c').path, 'a b:c');
    expect(hostname(urlsplit('http://[FE80::1%Et0]:1/')), 'fe80::1%Et0');
    expect(hostname(urlsplit('file:///x')), isNull);
    expect(hostname(urlsplit('http://[v1.a]')), 'v1.a');
  });

  test('urlsplit raises where Python does', () {
    for (final bad in [
      'http://[::1',
      'http://::1]',
      'http://a[::1]',
      'http://[::1]a',
      'http://[1.2.3.4]',
      'http://[x]',
      'http://[v1]',
      'http://[::1%]',
      'http://[::1%a%b]',
      'http://[@host',
      'http://[]@host',
      'http://a\uff0fb',
      'http://a\u2100b',
    ]) {
      expect(() => urlsplit(bad), throwsA(isA<ValueError>()), reason: bad);
    }
  });

  test('urlunsplit', () {
    for (final (url, out) in [
      ('http://h?#', 'http://h'),
      ('file:///a', 'file:///a'),
      ('mailto:a@b', 'mailto:a@b'),
      ('////a', '////a'),
      ('http:a?b#c', 'http:a?b#c'),
    ]) {
      expect(urlunsplit(urlsplit(url)), out, reason: url);
    }
    expect(
      urlunsplit((
        scheme: '', netloc: 'h', path: 'a', query: '', fragment: '', //
      )),
      '//h/a',
    );
  });

  test('parseQsl and urlencode', () {
    expect(parseQsl('a=1&&b&c=&d=%zz%4&e=+%2B'), [
      ('a', '1'),
      ('d', '%zz%4'),
      ('e', ' +'),
    ]);
    expect(parseQsl('b&q=%FF', keepBlankValues: true), [
      ('b', ''),
      ('q', '\ufffd'),
    ]);
    expect(parseQsl('q=%EF%BB%BFx'), [('q', '\ufeffx')]);
    expect(parseQsl('q=é%41'), [('q', 'éA')]);
    expect(unquotePlusStrict('%C3é'), isNull);
    expect(urlencode([('a b', 'é*~_.-/')]), 'a+b=%C3%A9%2A~_.-%2F');
    expect(urlencode([('*', '\n')], safe: '*'), '*=%0A');
  });

  test('a host is lowered as Python lowers it', () {
    for (final (host, lowered) in [
      ('İ.pl', 'i̇.pl'),
      ('AΣ-x.pl', 'aς-x.pl'),
      ('AΣ.pl', 'aσ.pl'),
      ('AΣA', 'aσa'),
      ('Σ', 'σ'),
    ]) {
      expect(hostname(urlsplit('http://$host/')), lowered, reason: host);
    }
  });
}
