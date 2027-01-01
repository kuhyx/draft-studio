/// PDF export and WhatsApp copy (`tests/e2e/test_export.py`): both disabled
/// until approved; one click does it; an edit disables them again. Needs
/// poppler.
@Tags(['live'])
library;

import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../support/imgdata.dart';
import 'editor.dart';
import 'env.dart';

const _intro =
    'Ten tekst sprawdza eksport do PDF: **pogrubienie**, *kursywa* i '
    '[link](https://example.com).';

final String _text = [
  '# Instrukcja dla Pani Anny',
  _intro,
  for (var n = 1; n < 9; n++)
    '## Krok $n\n\nZaloguj się i kliknij przycisk numer $n. Zażółć gęślą jaźń.',
  '![](assets/{shot})',
  '- punkt pierwszy\n- punkt drugi',
].join('\n\n');

const _waText =
    '# Plan na jutro\n\n**Termin:** jutro, *proszę* ~~nie~~ dziś.\n\n'
    '1. Otwórz [panel](https://example.com).\n'
    '   ![Zrzut panelu](assets/{shot})\n2. Wpisz kod `A1`.\n\n'
    '![](assets/{shot})\n\n> Dziękuję, Ewa';
const _waExpected =
    '*Plan na jutro*\n\n*Termin:* jutro, _proszę_ ~nie~ dziś.\n\n'
    '1. Otwórz panel (https://example.com).\n2. Wpisz kod ```A1```.\n\n'
    '> Dziękuję, Ewa';

void main() {
  final env = useEnv();

  /// A text draft in the editing phase holding [text] with a picture; its id.
  Future<String> textDraft(String text, int width, int height) async {
    final server = env().server;
    final made = await server.post('/api/drafts', {'kind': 'text'});
    final id = (made! as Draft)['id']! as String;
    final asset = await server.upload(
      '/api/drafts/$id/assets?name=shot.png',
      png(width: width, height: height),
    );
    final name = (asset! as Draft)['name']! as String;
    await server.post('/api/drafts/$id', {
      'text': text.replaceAll('{shot}', name),
      'phase': 'editing',
    }, method: 'PUT');
    return id;
  }

  Future<int> exportStatus(String id) async {
    try {
      await env().server.get('/api/drafts/$id/export.pdf');
      return 200;
    } on Refused catch (e) {
      return e.status;
    }
  }

  Future<File> downloaded(Directory folder) async {
    for (var i = 0; i < 900; i++) {
      final files = folder.listSync().whereType<File>().toList();
      final done = files.where(
        (f) => f.path.endsWith('.pdf') && f.lengthSync() > 0,
      );
      if (done.isNotEmpty &&
          !files.any((f) => f.path.endsWith('.crdownload'))) {
        return done.first;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    throw StateError('no .pdf in ${folder.path}');
  }

  test('pdf export', () async {
    final Env(:b, :base, :server) = env();
    final id = await textDraft(_text, 640, 900);
    await b.goto('$base/d/?id=$id');
    await env().inEditor();
    await env().written();
    // Not approved: shown, but disabled for clicks and screen readers, and the
    // route refuses. The node holds its name and no other text.
    var button = await b.find('#exportPdf', role: 'button');
    expect(button.disabled, isTrue);
    expect(button.name, env().label('exportPdf'));
    expect(await exportStatus(id), 409);
    await b.screenshot('export-off');

    await b.click('#approve');
    const enabled =
        "window.__e2e.find('#exportPdf', null, false)[0] "
        "?.getAttribute('aria-disabled') !== 'true'";
    await b.wait(enabled, what: 'export enabled');
    await b.screenshot('export-on');

    final downloads = Directory(p.join(server.root, 'downloads'))..createSync();
    await b.call('Browser.setDownloadBehavior', {
      'behavior': 'allow',
      'downloadPath': downloads.path,
    });
    await b.click('#exportPdf');
    final pdf = await downloaded(downloads);
    expect(p.basename(pdf.path), 'Instrukcja-dla-Pani-Anny.pdf');
    expect(String.fromCharCodes(pdf.readAsBytesSync().take(5)), '%PDF-');
    final info = await Process.run('pdfinfo', [pdf.path]);
    expect(info.exitCode, 0);
    final out = '${info.stdout}';
    final pages = RegExp(r'^Pages:\s+(\d+)', multiLine: true).firstMatch(out)!;
    expect(int.parse(pages[1]!), greaterThanOrEqualTo(2), reason: out);
    expect(out, contains('pts (A4)'));
    final shots = p.dirname(await b.screenshot('export-after'));
    final render = await Process.run('pdftoppm', [
      ...['-png', '-r', '60', '-f', '1', '-l', '1'],
      pdf.path,
      p.join(shots, 'export-page'),
    ]);
    expect(render.exitCode, 0);
    expect(
      Directory(shots).listSync().map((f) => p.basename(f.path)),
      contains(startsWith('export-page')),
    );
    pdf.copySync(p.join(shots, p.basename(pdf.path)));

    // An edit drops the approval: the button goes back to disabled.
    // To the end of the long text and back: the field keeps the focus while the
    // picture scrolls in and out.
    final field = await env().textShown();
    await b.clickAt(field.x + 60, field.y + 300);
    for (final way in ['ArrowDown', 'ArrowUp']) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      for (var line = 0; line < 40; line++) {
        await b.key(way);
      }
    }
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(await b.focusedText(), isNotEmpty, reason: 'focus kept');
    await env().caret(0);
    await b.type('Hej! ');
    await b.wait('!($enabled)', what: 'export disabled');
    button = await b.find('#exportPdf');
    expect(button.disabled, isTrue);
    await b.wait("document.body.dataset.status === 'saved'", what: 'saved');
    expect(await exportStatus(id), 409);
    // Every render cleaned up.
    expect(Directory(p.join(server.data, 'export')).listSync(), isEmpty);
  });

  test('copy for WhatsApp', () async {
    final Env(:b, :base) = env();
    final id = await textDraft(_waText, 64, 64);
    await b.call('Browser.grantPermissions', {
      'origin': base,
      'permissions': ['clipboardReadWrite', 'clipboardSanitizedWrite'],
    });
    // Headless pages may count as unfocused, and the clipboard refuses an
    // unfocused document.
    await b.call('Emulation.setFocusEmulationEnabled', {'enabled': true});
    await b.goto('$base/d/?id=$id');
    await env().inEditor();
    await env().written();
    var button = await b.find('#copyWhatsapp', role: 'button');
    expect(button.disabled, isTrue);
    expect(button.name, env().label('copyWhatsapp'));

    await b.click('#approve');
    await b.wait(
      "window.__e2e.find('#copyWhatsapp', null, false)[0] "
      "?.getAttribute('aria-disabled') !== 'true'",
      what: 'copy enabled',
    );
    await b.js("navigator.clipboard.writeText('')");
    button = await b.find('#copyWhatsapp');
    // Only the icon: the error's own bubble may lie on the button's edge.
    Future<String> icon() => b.pixelsIn(
      button.x + button.w / 2 - 12,
      button.y + button.h / 2 - 12,
      24,
      24,
    );
    // The button fades in when it can be pressed: wait until it stands still.
    var glyph = await icon();
    for (var last = ''; last != glyph;) {
      last = glyph;
      await Future<void>.delayed(const Duration(milliseconds: 300));
      glyph = await icon();
    }
    await b.clickAt(button.x + button.w / 2, button.y + button.h / 2);
    await b.mouse('mouseMoved', 0, 0);
    await b.wait(
      "navigator.clipboard.readText().then(t => t !== '')",
      what: 'clipboard written',
    );
    // The check glyph, then the icon back: only paint, so compared as pixels.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(await icon(), isNot(glyph), reason: 'check glyph');
    expect(await b.js('navigator.clipboard.readText()'), _waExpected);
    await b.screenshot('whatsapp-copied');
    await Future<void>.delayed(const Duration(seconds: 3));
    expect(await icon(), glyph, reason: 'icon back');

    // A refused clipboard write goes to the generic error status, and nothing
    // flashes.
    await b.js(
      'navigator.clipboard.writeText = () => '
      "Promise.reject(new Error('denied'))",
    );
    await b.click('#copyWhatsapp');
    await b.wait("document.body.dataset.status === 'error'", what: 'error');
    await b.mouse('mouseMoved', 0, 0);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(await icon(), glyph, reason: 'nothing flashes');
  });
}
