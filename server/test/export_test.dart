import 'dart:convert';
import 'dart:io';

import 'package:draft_studio_server/src/env.dart';
import 'package:draft_studio_server/src/export.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/imgdata.dart';
import 'support/temp.dart';

/// A shell script that answers like `chromium --print-to-pdf`; it keeps its
/// arguments, one per line, in the returned log.
(String, String) fakeChromium(String mode) {
  final dir = tempDir();
  final binary = p.join(dir, 'chromium-$mode');
  final log = p.join(dir, 'argv');
  final act = switch (mode) {
    'sleep' => 'sleep 30',
    'fail' => 'echo ${'x' * 600} >&2; exit 3',
    'empty' => 'exit 0',
    'locked' =>
      r'''
for a; do case "$a" in --print-to-pdf=*) out="${a#*=}";; esac; done
echo '%PDF-1.7' > "$out"; d="$(dirname "$out")/locked"; mkdir -p "$d/x"
chmod 500 "$d"''',
    _ =>
      r'''
for a; do case "$a" in --print-to-pdf=*) out="${a#*=}";; esac; page="$a"; done
{ echo '%PDF-1.7 fake'; cat "${page#file://}"; } > "$out"''',
  };
  File(
    binary,
  ).writeAsStringSync('#!/bin/sh\nprintf \'%s\\n\' "\$@" > \'$log\'\n$act\n');
  Process.runSync('chmod', ['+x', binary]);
  return (binary, log);
}

Matcher fails(String code, int status) => throwsA(
  isA<ExportError>()
      .having((e) => e.code, 'code', code)
      .having((e) => e.status, 'status', status),
);

void main() {
  setUp(ownEnvironment);

  test('the document is A4, UTF-8 and readable on a phone', () {
    final page = document(
      'Instrukcja <dla> Anny',
      'pl',
      '# Tytuł\n\nTekst **ważny**.',
      (name) => throw StateError(name),
    );
    expect(page, startsWith('<!doctype html>'));
    expect(page, contains('<meta charset="utf-8">'));
    expect(page, contains('<html lang="pl">'));
    expect(page, contains('<title>Instrukcja &lt;dla&gt; Anny</title>'));
    expect(page, contains('size: A4'));
    expect(page, contains('max-width: 100%'));
    expect(page, contains('break-inside: avoid'));
    expect(page, contains('<h1>Tytuł</h1>'));
    expect(page, contains('<strong>ważny</strong>'));
    expect(
      document('t', '', 'x', (_) => (const [], '')),
      contains('lang="und"'),
    );
  });

  test('images are inlined as data URIs', () {
    final data = png();
    final seen = <String>[];
    final page = document(
      't',
      'en',
      '![shot](assets/a.png)\n![](https://x.y/z.png)\n![](assets/../x.png)',
      (name) {
        seen.add(name);
        return (data, 'image/png');
      },
    );
    expect(
      page,
      contains(
        '<img src="data:image/png;base64,${base64Encode(data)}" alt="shot">',
      ),
    );
    expect(page, isNot(contains('x.y/z.png')));
    expect(page, isNot(contains('../x.png')));
    expect(seen, ['a.png']);
  });

  test('the title is the subject, else the first line of text', () {
    const cases = [
      ('Umowa', '# Inne\n', 'Umowa'),
      ('', '\n\n# Instrukcja dla **Pani** Anny\nx', 'Instrukcja dla Pani Anny'),
      ('', 'Zwykły tekst [link](https://a.b)\n', 'Zwykły tekst link'),
      ('  ', '![](assets/a.png)\n\n', ''),
    ];
    for (final (subject, text, want) in cases) {
      expect(titleOf({'subject': subject}, text), want);
    }
  });

  test('the file name keeps Polish letters and has an ASCII fallback', () {
    final header = disposition('Instrukcja: łódź/żółw? Ąę');
    latin1.encode(header);
    expect(
      header,
      startsWith('attachment; filename="Instrukcja-lodz-zolw-Ae.pdf"; '),
    );
    expect(
      header,
      endsWith(
        "filename*=UTF-8''Instrukcja-%C5%82%C3%B3d%C5%BA-"
        '%C5%BC%C3%B3%C5%82w-%C4%84%C4%99.pdf',
      ),
    );
    expect(disposition(''), startsWith('attachment; filename="draft.pdf"'));
    expect(
      disposition('??? ***'),
      startsWith('attachment; filename="draft.pdf"'),
    );
    expect(disposition('漢字'), startsWith('attachment; filename="draft.pdf"'));
    expect(disposition('a' * 300), contains('filename="${'a' * 80}.pdf"'));
    // A decomposed letter comes out joined; full width ones turn plain.
    expect(disposition('Zo\u0301ł ＡＢ１'), contains('"Zol-AB1.pdf"'));
    expect(disposition('Zo\u0301ł'), endsWith("''Z%C3%B3%C5%82.pdf"));
  });

  test('chromium prints headless with its own profile', () async {
    final (binary, log) = fakeChromium('ok');
    final work = workDir(tempDir());
    final pdf = await render('<p>hi</p>', work, chromium: binary);
    expect(latin1.decode(pdf), allOf(startsWith('%PDF-'), contains('<p>hi')));
    final args = File(log).readAsLinesSync();
    expect(
      args,
      containsAll([
        '--headless=new',
        '--no-pdf-header-footer',
        '--disable-extensions',
      ]),
    );
    final profile = args
        .firstWhere((a) => a.startsWith('--user-data-dir='))
        .split('=')[1];
    expect(p.isWithin(work, profile), isTrue);
    expect(args.last, startsWith('file:///'));
    expect(Directory(work).listSync(), isEmpty);
  });

  test('no chromium is a named error', () {
    final work = tempDir();
    expect(
      render('x', work, chromium: p.join(work, 'no')),
      fails('no-chromium', 503),
    );
  });

  test('a timeout kills chromium', () async {
    final (binary, _) = fakeChromium('sleep');
    final work = tempDir();
    await expectLater(
      render(
        'x',
        work,
        chromium: binary,
        timeout: const Duration(milliseconds: 500),
      ),
      fails('pdf-timeout', 504),
    );
    expect(Directory(work).listSync(), isEmpty);
  });

  test('a failed or empty print is named', () async {
    for (final mode in ['fail', 'empty']) {
      final (binary, _) = fakeChromium(mode);
      await expectLater(
        render('x', tempDir(), chromium: binary),
        fails('pdf-failed', 502),
      );
    }
  });

  test('binary and timeout come from the environment', () async {
    final (binary, _) = fakeChromium('sleep');
    environment['DRAFT_STUDIO_CHROMIUM'] = binary;
    environment['DRAFT_STUDIO_PDF_TIMEOUT'] = '0.3';
    await expectLater(render('x', tempDir()), fails('pdf-timeout', 504));
  });

  test('a throwaway dir that cannot be removed does not fail', () async {
    final (binary, _) = fakeChromium('locked');
    final work = tempDir();
    addTearDown(() => Process.runSync('chmod', ['-R', 'u+w', work]));
    final pdf = await render('x', work, chromium: binary);
    expect(latin1.decode(pdf), startsWith('%PDF-'));
  });
}
