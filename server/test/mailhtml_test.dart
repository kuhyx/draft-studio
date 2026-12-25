import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:draft_studio_server/src/address.dart';
import 'package:draft_studio_server/src/assets.dart';
import 'package:draft_studio_server/src/mail.dart';
import 'package:draft_studio_server/src/mailhtml.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart' hide escape;

import 'support/imgdata.dart';
import 'support/temp.dart';

void main() {
  late String folder;
  setUp(() => folder = Directory(tempDir()).resolveSymbolicLinksSync());

  Loader loader([Map<String, List<int>> files = const {}]) {
    for (final MapEntry(key: name, value: data) in files.entries) {
      File(p.join(folder, name)).writeAsBytesSync(data);
    }
    return (name) {
      final file = File(p.join(folder, name));
      if (!file.existsSync()) throw AssetNotFound(name);
      final mime = name.endsWith('.jpg') ? 'image/jpeg' : 'image/png';
      return (file.path, file.readAsBytesSync(), mime);
    };
  }

  Mail mail(String text, [Map<String, List<int>> files = const {}]) =>
      build('a@b.c', 'S', text, loader(files));

  Matcher code(String code) =>
      throwsA(isA<MailError>().having((e) => e.code, 'code', code));

  test('plain paragraphs and line breaks', () {
    final m = mail('Hi Ann,\nsee below.\n\nBest,\nkuhy');
    expect(m.html, '<p>Hi Ann,<br>\nsee below.</p>\n<p>Best,<br>\nkuhy</p>');
    expect(m.text, 'Hi Ann,\nsee below.\n\nBest,\nkuhy');
    expect(m.attachments, isEmpty);
    expect(m.to, ['a@b.c']);
    expect(m.subject, 'S');
  });

  test('html is escaped', () {
    final m = mail('<script>alert("x")</script> & co');
    expect(m.html, isNot(contains('<script>')));
    expect(
      m.html,
      contains('&lt;script&gt;alert(&quot;x&quot;)&lt;/script&gt; &amp; co'),
    );
    expect(m.text, '<script>alert("x")</script> & co');
    expect(escape("'"), '&#x27;');
  });

  test('inline markup', () {
    final m = mail(
      r'A **bold** and *it* and _em_ and `co*de*` and \*lit\* '
      'snake_case_name __under__',
    );
    expect(
      m.html,
      '<p>A <strong>bold</strong> and <em>it</em> and <em>em</em> and '
      '<code>co*de*</code> and *lit* snake_case_name '
      '<strong>under</strong></p>',
    );
    expect(
      m.text,
      'A bold and it and em and co*de* and *lit* snake_case_name under',
    );
  });

  test('Polish letters are word characters', () {
    expect(mail('ą_b_ń').html, '<p>ą_b_ń</p>');
  });

  test('links only with safe schemes', () {
    final m = mail(
      '[site](https://x.org/a?b=1&c=2) [me](mailto:k@x.org) '
      '[bad](javascript:alert(1))',
    );
    expect(m.html, contains('<a href="https://x.org/a?b=1&amp;c=2">site</a>'));
    expect(m.html, contains('<a href="mailto:k@x.org">me</a>'));
    expect(m.html, isNot(contains('javascript')));
    expect(
      m.text,
      startsWith('site (https://x.org/a?b=1&c=2) me (mailto:k@x.org) bad'),
    );
    expect(mail('[https://x.org](https://x.org)').text, 'https://x.org');
  });

  test('headings, lists and code', () {
    final m = mail(
      '# Title\n\n- one\n* **two**\n\n1. first\n2) second\n\n'
      '```\n# not a heading\n- raw\n```\nafter',
    );
    expect(
      m.html,
      '<h1>Title</h1>\n<ul>\n<li>one</li>\n<li><strong>two</strong></li>\n'
      '</ul>\n<ol>\n<li>first</li>\n<li>second</li>\n</ol>\n'
      '<pre><code># not a heading\n- raw</code></pre>\n<p>after</p>',
    );
    expect(
      m.text,
      'Title\n\n• one\n• two\n\n1. first\n2) second\n\n'
      '# not a heading\n- raw\nafter',
    );
  });

  test('list then paragraph without a blank line', () {
    final m = mail('- one\nafter');
    expect(m.html, '<ul>\n<li>one</li>\n</ul>\n<p>after</p>');
    expect(m.text, '• one\nafter');
  });

  test('an unclosed fence runs to the end', () {
    final m = mail('```\ncode <b>');
    expect(m.html, '<pre><code>code &lt;b&gt;</code></pre>');
    expect(m.text, 'code <b>');
  });

  test('images become numbered inline attachments', () {
    final pic = png();
    final m = mail(
      'Look:\n![a chart](assets/chart-1.png)\n\n'
      '![](assets/photo.jpg) and ![again](assets/chart-1.png)',
      {'chart-1.png': pic, 'photo.jpg': jpeg},
    );
    expect(m.html, contains('<img src="cid:att0" alt="a chart">'));
    expect(m.html, contains('<img src="cid:att1" alt="">'));
    // Same file: one attachment, used again.
    expect(m.html, contains('<img src="cid:att0" alt="again">'));
    expect(m.attachments, [
      {
        'content':
            'sha256:${sha256.convert(pic)}:${p.join(folder, 'chart-1.png')}',
        'filename': 'chart-1.png',
        'mimeType': 'image/png',
        'inline': true,
      },
      {
        'content':
            'sha256:${sha256.convert(jpeg)}:${p.join(folder, 'photo.jpg')}',
        'filename': 'photo.jpg',
        'mimeType': 'image/jpeg',
        'inline': true,
      },
    ]);
    // Images are left out of the plain text; an image-only line leaves no hole.
    expect(m.text, 'Look:\n\n and ');
  });

  test('other images are dropped', () {
    final m = mail(
      'x ![](https://evil.example/p.png) ![](assets/../secret.png) y',
    );
    expect(m.html, isNot(contains('<img')));
    expect(m.html, isNot(contains('evil')));
    expect(m.attachments, isEmpty);
    expect(m.text, 'x   y');
  });

  test('a missing asset fails loudly', () {
    expect(() => mail('![](assets/gone.png)'), throwsA(isA<AssetNotFound>()));
  });

  test('images need a recipient', () {
    // The connector attaches files only to a mail that names an address.
    expect(
      () => build('', 'S', '![](assets/p.png)', loader({'p.png': png()})),
      code('no-recipient'),
    );
    expect(build('', 'S', 'no images', loader()).to, isEmpty);
  });

  test('attachment total cap', () {
    final files = {'big.png': List.filled(200, 0)};
    expect(
      () => build(
        'a@b.c',
        'S',
        '![](assets/big.png)',
        loader(files),
        maxBytes: 100,
      ),
      code('too-large'),
    );
    expect(maxAttachBytes, 25 * 1024 * 1024);
  });

  test('recipients', () {
    expect(recipients(' a@b.c, d@e.f ;g@h.i,, '), ['a@b.c', 'd@e.f', 'g@h.i']);
    expect(recipients(''), isEmpty);
    expect(recipients('Ann Nowak <ann@x.org>, b@y.org'), [
      'ann@x.org',
      'b@y.org',
    ]);
  });

  test('addresses as Python reads them', () {
    const cases = {
      'Ann Nowak': 'Ann',
      'a@b.c d': 'a@b.cd',
      'a@x@y': '',
      '"Nowak (PL)" <n@x.org> (home)': 'n@x.org',
      'n@x.org (unclosed': '',
      'n@x.org )(': '',
      r'\( n@x.org': '\\',
      r'a@x.org\': r'a@x.org\',
      '"a b"@x.org': '"a b"@x.org',
      'a . b @ x . org': 'a.b@x.org',
      'a@[1.2.3.4]': '',
      '<@relay,@other:u@x.org>': '',
      '<@relay:u@x.org>': 'u@x.org',
      '<:u@x.org>': 'u@x.org',
      '<a@b (c) .d>': 'a@b.d',
      r'"a\"b"@x.org': r'"a\"b"@x.org',
      'a (b) @ x (d) . org': 'a@x.org',
      'a@b@': '',
      'abc >': '',
      '<a@x.org> junk': '',
      'a@x.[y]': '',
      'a."b c".d@x.org': 'a."b c".d@x.org',
      'team: a@x.org;': 'a@x.org',
      'a@x.org b <c@x.org>': '',
      '<>': '',
      ':': '',
      '>': '',
      r'a@(c (d) \) e) x.org': 'a@x.org',
      '"open': 'open',
    };
    for (final MapEntry(key: entry, value: address) in cases.entries) {
      expect(addressOf(entry), address, reason: entry);
    }
  });

  test('payload drops empty fields', () {
    expect(build('', '', 'Hi', loader()).payload(), {
      'body': 'Hi',
      'htmlBody': '<p>Hi</p>',
    });
  });

  test('text without markup is unchanged', () {
    final rng = Random(20261127);
    const words = [
      'Hi', 'Ann', 'ąę', 'Zürich', '2026', 'a-b', 'x.y', '(ok)', //
      "we're", '50%', '@home', 'Q?', '&', '<i>',
    ];
    String word(int _) => words[rng.nextInt(words.length)];
    for (var run = 0; run < 300; run++) {
      final lines = List.generate(
        rng.nextInt(8) + 1,
        (_) => List.generate(rng.nextInt(7), word).join(' '),
      );
      final text = lines.join('\n') + ['', '\n', '\n\n'][rng.nextInt(3)];
      expect(build('a@b.c', 'S', text, loader()).text, text);
    }
  });

  test('blockquote lines become one quote', () {
    final m = mail('Intro\n> Hi **Ann**,\n>see below\n>\n> Best\nAfter');
    expect(
      m.html,
      '<p>Intro</p>\n<blockquote>\n<p>Hi <strong>Ann</strong>,<br>\n'
      'see below</p>\n<p>Best</p>\n</blockquote>\n<p>After</p>',
    );
    expect(m.text, 'Intro\n> Hi Ann,\n> see below\n>\n> Best\nAfter');
    expect(m.html, isNot(contains('&gt;')));
  });

  test('a blockquote holds headings, lists and code', () {
    final m = mail('> # Title\n> - one\n> - two\n>\n> ```\n> a < b\n> ```');
    expect(
      m.html,
      '<blockquote>\n<h1>Title</h1>\n<ul>\n<li>one</li>\n<li>two</li>\n'
      '</ul>\n<pre><code>a &lt; b</code></pre>\n</blockquote>',
    );
    expect(m.text, '> Title\n> • one\n> • two\n>\n> a < b');
  });

  test('a nested blockquote leaks no raw markers', () {
    final m = mail('> outer\n>> inner\n> > deeper\n\nafter');
    expect(
      m.html,
      '<blockquote>\n<p>outer</p>\n<blockquote>\n<p>inner<br>\ndeeper</p>\n'
      '</blockquote>\n</blockquote>\n<p>after</p>',
    );
    expect(m.text, '> outer\n> > inner\n> > deeper\n\nafter');
  });

  test('an escaped marker is text and a blank line ends the quote', () {
    final m = mail('\\> not a quote\n\n> one\n\n> two');
    expect(
      m.html,
      '<p>&gt; not a quote</p>\n<blockquote>\n<p>one</p>\n</blockquote>\n'
      '<blockquote>\n<p>two</p>\n</blockquote>',
    );
    expect(m.text, '> not a quote\n\n> one\n\n> two');
  });
}
