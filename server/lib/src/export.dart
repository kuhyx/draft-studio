/// Approved draft -> PDF: an A4 HTML page printed by headless chromium.
///
/// The markdown goes through mailhtml (the same subset the Gmail draft gets),
/// with stored images inlined as data URIs, so chromium loads nothing from
/// disk or the network. The print CSS targets reading on a phone: a large body
/// font, images no wider than the page and never split across pages.
///
/// Each render gets its own throwaway dir under the data dir (page, PDF and
/// the chromium profile), removed afterwards: never /tmp, never kuhy's
/// profile.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:draft_studio_server/src/assets.dart';
import 'package:draft_studio_server/src/env.dart';
import 'package:draft_studio_server/src/errors.dart';
import 'package:draft_studio_server/src/group.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/log.dart';
import 'package:draft_studio_server/src/mailhtml.dart' as mailhtml;
import 'package:draft_studio_server/src/translit.dart';
import 'package:path/path.dart' as p;

/// /usr/local/bin/chromium is a hosts-file wrapper on kuhy's box: this is the
/// real binary.
const String chromiumPath = '/usr/bin/chromium';

/// Generous: the e2e suite runs chromium at 10 % of one CPU.
const double timeoutS = 60;

const _nameMax = 80;

final RegExp _plainRe = RegExp(
  '!\\[[^\\]\\n]*\\]\\([^)${mailhtml.pySpace}]+\\)'
  '|\\[([^\\]\\n]+)\\]\\([^)${mailhtml.pySpace}]+\\)|[*_`]+',
  unicode: true,
);
final RegExp _edgesRe = RegExp(
  '^[${mailhtml.pySpace}]+|[${mailhtml.pySpace}]+\$',
  unicode: true,
);
final RegExp _wordRe = RegExp(r'[\p{L}\p{N}\p{M}]+', unicode: true);

/// Gives the bytes and type of a stored image.
typedef ImageLoader = (List<int> data, String mime) Function(String name);

/// The page's print styles.
const String css = '''

@page { size: A4; margin: 10mm; }
html { font-family: "Noto Sans", "DejaVu Sans", sans-serif; font-size: 18pt; line-height: 1.45; color: #111; }
body { margin: 0; overflow-wrap: anywhere; }
h1 { font-size: 26pt; } h2 { font-size: 22pt; } h3, h4, h5, h6 { font-size: 19pt; }
h1, h2, h3, h4, h5, h6 {
  line-height: 1.2; margin: 1.1em 0 0.4em; break-after: avoid; page-break-after: avoid;
}
p, ul, ol { margin: 0 0 0.6em; }
blockquote { margin: 0 0 0.6em 2mm; padding-left: 4mm; border-left: 1mm solid #ccc; }
blockquote > :last-child { margin-bottom: 0; }
a { color: #0b57d0; }
code, pre { font-family: "Noto Sans Mono", "DejaVu Sans Mono", monospace; font-size: 0.85em; }
pre { white-space: pre-wrap; background: #f3f3f3; padding: 3mm; border-radius: 2mm; }
img {
  display: block; max-width: 100%; height: auto; max-height: 260mm; margin: 3mm auto;
  border: 0.3mm solid #ccc; break-inside: avoid; page-break-inside: avoid;
}
''';

/// The PDF could not be made.
class ExportError extends RuntimeError {
  /// Fails with the API error [code] and HTTP [status].
  const new(this.code, this.status) : super(code);

  /// The API error code.
  final String code;

  /// The HTTP status.
  final int status;
}

/// Stored images (assets/name) as data URIs; any other src is dropped.
mailhtml.ImgSrc _dataUris(ImageLoader load) => (ref) {
  if (!ref.startsWith('assets/')) return null;
  final name = ref.substring('assets/'.length);
  if (!assetNameRe.hasMatch(name)) return null;
  final (data, mime) = load(name);
  return 'data:$mime;base64,${base64Encode(data)}';
};

/// The whole HTML page chromium prints.
String document(String title, String lang, String markdown, ImageLoader load) {
  final body = mailhtml.htmlBody(markdown, _dataUris(load));
  return '<!doctype html>\n'
      '<html lang="${mailhtml.escape(lang.isEmpty ? 'und' : lang)}">\n'
      '<head>\n<meta charset="utf-8">\n'
      '<title>${mailhtml.escape(title)}</title>\n'
      '<style>$css</style>\n</head>\n<body>\n$body\n</body>\n</html>\n';
}

String _strip(String text) => text.replaceAll(_edgesRe, '');

/// The subject, else the first line of text without heading marks and inline
/// markup.
String titleOf(Json meta, String text) {
  final raw = meta['subject'];
  final subject = raw is String ? _strip(raw) : '';
  if (subject.isNotEmpty) return subject;
  for (final line in text.split('\n')) {
    final bare = _strip(line.replaceFirst(RegExp('^#+'), ''));
    final plain = _strip(
      bare.replaceAllMapped(_plainRe, (match) => match[1] ?? ''),
    );
    if (plain.isNotEmpty) return plain;
  }
  return '';
}

/// Letters and their combining marks joined, as far as a file name needs.
String _compose(String text) {
  final out = <int>[];
  for (final rune in text.runes) {
    final pair = compositions[rune];
    final at = pair == null || out.isEmpty
        ? -1
        : pair.$1.runes.toList().indexOf(out.last);
    if (at < 0) {
      out.add(rune);
    } else {
      out.last = pair!.$2.runes.elementAt(at);
    }
  }
  return String.fromCharCodes(out);
}

final Map<int, String> _ascii = {
  for (final MapEntry(key: plain, value: from) in asciiFolds.entries)
    for (final rune in from.runes) rune: plain,
  // Full width letters and digits sit at a fixed distance from ASCII.
  for (final char in _wordRe.allMatches(
    String.fromCharCodes(List.generate(94, (i) => 33 + i)),
  ))
    for (final rune in char[0]!.runes) rune + 0xfee0: String.fromCharCode(rune),
};

String _fold(int rune) =>
    rune < 0x80 ? String.fromCharCode(rune) : _ascii[rune] ?? '';

/// Content-Disposition for the download: an ASCII file name plus the UTF-8
/// one (RFC 6266).
String disposition(String title) {
  final words = [
    for (final match in _wordRe.allMatches(_compose(title))) match[0]!,
  ].join('-');
  var stem = String.fromCharCodes(words.runes.take(_nameMax));
  if (stem.isEmpty) stem = 'draft';
  var ascii = stem.runes
      .map(_fold)
      .join()
      .replaceAll(RegExp('-{2,}'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  if (ascii.isEmpty) ascii = 'draft';
  return 'attachment; filename="$ascii.pdf"; '
      "filename*=UTF-8''${Uri.encodeComponent(stem)}.pdf";
}

/// Where renders put their throwaway dirs.
String workDir(String dataRoot) => p.join(dataRoot, 'export');

String? _setting(String name) {
  final value = getenv(name);
  return value == null || value.isEmpty ? null : value;
}

bool _runnable(String path) {
  final stat = FileStat.statSync(path);
  return stat.type == FileSystemEntityType.file && stat.mode & 0x49 != 0;
}

/// Prints [page] to PDF bytes with headless chromium, or throws a named
/// [ExportError].
Future<Uint8List> render(
  String page,
  String work, {
  String? chromium,
  Duration? timeout,
}) async {
  final binary = chromium ?? _setting('DRAFT_STUDIO_CHROMIUM') ?? chromiumPath;
  final env = _setting('DRAFT_STUDIO_PDF_TIMEOUT');
  final seconds = env == null ? timeoutS : double.parse(env);
  final limit = timeout ?? Duration(microseconds: (seconds * 1000000).round());
  if (!_runnable(binary)) {
    log.severe('pdf export: no chromium at $binary');
    throw const ExportError('no-chromium', 503);
  }
  Directory(work).createSync(recursive: true);
  final tmp = Directory(p.absolute(work)).createTempSync('pdf-');
  try {
    final html = File(p.join(tmp.path, 'page.html'))..writeAsStringSync(page);
    final out = File(p.join(tmp.path, 'out.pdf'));
    // Own group: on timeout the renderer, GPU and zygote die too. Without
    // DISPLAY: even headless it connects to X, and waited 92 s while X hung.
    final process = await startGroup([
      binary,
      '--headless=new',
      '--no-pdf-header-footer',
      '--print-to-pdf=${out.path}',
      '--user-data-dir=${p.join(tmp.path, 'profile')}',
      '--disable-extensions',
      '--disable-gpu',
      '--no-first-run',
      '--no-default-browser-check',
      '--disable-background-networking',
      Uri.file(html.path).toString(),
    ], env: {...Platform.environment}..remove('DISPLAY'));
    final drained = process.stdout.drain<void>();
    final errors = process.stderr.fold<List<int>>(
      [],
      (all, chunk) => all..addAll(chunk),
    );
    final int code;
    try {
      code = await process.exitCode.timeout(limit);
    } on TimeoutException {
      final after = limit.inMilliseconds / 1000;
      log.severe('pdf export: chromium timed out after ${after}s');
      throw const ExportError('pdf-timeout', 504);
    } finally {
      killGroup(process);
      await process.exitCode;
      await drained;
      await errors;
    }
    final data = out.existsSync() ? out.readAsBytesSync() : Uint8List(0);
    if (code != 0 || !String.fromCharCodes(data.take(5)).startsWith('%PDF-')) {
      final said = utf8.decode(await errors, allowMalformed: true);
      final tail = said.length > 500 ? said.substring(said.length - 500) : said;
      log.severe('pdf export: chromium exit $code: $tail');
      throw const ExportError('pdf-failed', 502);
    }
    return data;
  } finally {
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException catch (e) {
      log.warning('pdf export: ${e.message}');
    }
  }
}
