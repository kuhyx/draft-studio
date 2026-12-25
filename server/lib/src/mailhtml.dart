/// Draft markdown -> Gmail htmlBody, a plain-text body and inline image
/// attachments.
///
/// Only the subset a mail needs: paragraphs (a single newline is a line
/// break), # headings, > quotes, - / 1. lists, ``` fences, **bold**,
/// *italic*, `code`, `[links](https://...)` and `![](assets/<name>)` images.
/// Everything is HTML-escaped first. Text with none of that syntax comes back
/// unchanged as the plain body. The plain body keeps the source line by line,
/// so blank lines survive; images are left out of it.
///
/// Only images stored with the draft are attached: the connector removes every
/// other image from htmlBody, so a remote or odd src is dropped here, visibly.
library;

import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:draft_studio_server/src/address.dart';
import 'package:draft_studio_server/src/assets.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/mail.dart';

/// The connector's cap on all attachments of one mail.
const int maxAttachBytes = 25 * 1024 * 1024;

/// Gives the file of a stored image: its path, bytes and type.
typedef Loader = (String path, List<int> bytes, String mime) Function(String);

/// `![](src)` -> the `<img src>` to write, or null to drop the image.
typedef ImgSrc = String? Function(String src);

// Python's \s and \w inside a class, so both servers split words alike.
/// What Python's `\s` matches, to put inside a class.
const pySpace =
    r'\t-\r\x1c- \x85\xa0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000';
const _w = r'\p{L}\p{N}_';

RegExp _re(String source, {bool caseSensitive = true}) =>
    RegExp(source, unicode: true, dotAll: true, caseSensitive: caseSensitive);

final RegExp _inlineRe = _re(
  r'\\(?<esc>[\\`*_{}\[\]()#+\-.!>])'
  r'|`(?<code>[^`\n]+)`'
  '|!\\[(?<alt>[^\\]\\n]*)\\]\\((?<src>[^)$pySpace]+)\\)'
  '|\\[(?<label>[^\\]\\n]+)\\]\\((?<href>[^)$pySpace]+)\\)'
  '|\\*\\*(?=[^$pySpace])(?<b1>.+?)(?<=[^$pySpace])\\*\\*'
  '|__(?=[^$pySpace])(?<b2>.+?)(?<=[^$pySpace])__(?![$_w])'
  '|(?<![$_w*\\\\])\\*(?=[^$pySpace*])(?<i1>.+?)(?<=[^$pySpace*\\\\])\\*(?![$_w*])'
  '|(?<![$_w\\\\])_(?=[^${pySpace}_])(?<i2>.+?)(?<=[^${pySpace}_\\\\])_(?![$_w])',
);
final RegExp _headingRe = _re('^(#{1,6})[$pySpace]+(.*)\$');
final RegExp _bulletRe = _re('^[-*+][$pySpace]+(.*)\$');
final RegExp _numberRe = _re('^(\\p{Nd}{1,9}[.)])[$pySpace]+(.*)\$');
final RegExp _imageOnlyRe = _re(
  '^[$pySpace]*(?:!\\[[^\\]\\n]*\\]\\([^)$pySpace]+\\)[$pySpace]*)+\$',
);
final RegExp _blankRe = _re('^[$pySpace]*\$');
final RegExp _quoteRe = _re(r'^>[ ]?(.*)$');
final RegExp _safeHrefRe = _re('^(?:https?://|mailto:)', caseSensitive: false);
const _fence = '```';

/// [text] safe inside HTML and its attributes, spelled like Python's
/// `html.escape`.
String escape(String text) => text
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#x27;');

/// The To field as plain addresses (the connector takes no display names),
/// `,` or `;` separated.
List<String> recipients(String to) => [
  for (final part in to.split(RegExp('[,;]')))
    if (addressOf(part) case final address when address.isNotEmpty) address,
];

/// Inline attachments in first-use order; one per stored file.
class _Images {
  new(this._load, this._maxBytes);

  final Loader _load;
  final int _maxBytes;
  final List<Json> attachments = [];
  final Map<String, int> _index = {};
  int _total = 0;

  String? cid(String src) {
    if (!src.startsWith('assets/')) return null;
    final name = src.substring('assets/'.length);
    if (!assetNameRe.hasMatch(name)) return null;
    var index = _index[name];
    if (index == null) {
      final (path, data, mime) = _load(name);
      _total += data.length;
      if (_total > _maxBytes) throw const MailError('too-large');
      final real = File(path).resolveSymbolicLinksSync();
      index = _index[name] = attachments.length;
      attachments.add({
        'content': 'sha256:${sha256.convert(data)}:$real',
        'filename': name,
        'mimeType': mime,
        'inline': true,
      });
    }
    return 'cid:att$index';
  }
}

/// (html, plain text) of one line of inline markdown.
(String, String) _inline(String src, ImgSrc images) {
  final html = StringBuffer();
  final text = StringBuffer();
  var pos = 0;
  for (final match in _inlineRe.allMatches(src)) {
    final between = src.substring(pos, match.start);
    pos = match.end;
    final (h, t) = _token(match, images);
    html
      ..write(escape(between))
      ..write(h);
    text
      ..write(between)
      ..write(t);
  }
  final rest = src.substring(pos);
  html.write(escape(rest));
  text.write(rest);
  return (html.toString(), text.toString());
}

(String, String) _token(RegExpMatch match, ImgSrc images) {
  String? group(String name) => match.namedGroup(name);
  if (group('esc') case final esc?) return (escape(esc), esc);
  if (group('code') case final code?) {
    return ('<code>${escape(code)}</code>', code);
  }
  if (group('src') case final src?) {
    final cid = images(src);
    if (cid == null) return ('', '');
    return ('<img src="$cid" alt="${escape(group('alt')!)}">', '');
  }
  if (group('href') case final href?) {
    final (html, text) = _inline(group('label')!, images);
    if (!_safeHrefRe.hasMatch(href)) return (html, text);
    return (
      '<a href="${escape(href)}">$html</a>',
      text == href ? text : '$text ($href)',
    );
  }
  final strong = group('b1') ?? group('b2');
  final tag = strong == null ? 'em' : 'strong';
  final (html, text) = _inline(strong ?? group('i1') ?? group('i2')!, images);
  return ('<$tag>$html</$tag>', text);
}

/// (html blocks, plain lines). The plain lines follow the source one by one.
(List<String>, List<String>) _blocks(List<String> lines, ImgSrc images) {
  final blocks = <String>[];
  final plain = <String>[];
  final para = <String>[];
  final items = <String>[];
  var kind = '';

  void close() {
    if (para.isNotEmpty) {
      blocks.add('<p>${para.join('<br>\n')}</p>');
      para.clear();
    }
    if (items.isNotEmpty) {
      final list = [for (final item in items) '<li>$item</li>'].join('\n');
      blocks.add('<$kind>\n$list\n</$kind>');
      items.clear();
    }
    kind = '';
  }

  var i = 0;
  while (i < lines.length) {
    final line = lines[i++];
    if (line.startsWith(_fence)) {
      close();
      final code = <String>[];
      while (i < lines.length && !lines[i].startsWith(_fence)) {
        code.add(lines[i++]);
      }
      i++;
      blocks.add('<pre><code>${escape(code.join('\n'))}</code></pre>');
      plain.addAll(code);
      continue;
    }
    if (_blankRe.hasMatch(line)) {
      close();
      plain.add(line);
      continue;
    }
    if (_quoteRe.firstMatch(line) case final quote?) {
      close();
      final quoted = [quote[1]!];
      while (i < lines.length && _quoteRe.hasMatch(lines[i])) {
        quoted.add(_quoteRe.firstMatch(lines[i++])![1]!);
      }
      final (inner, innerPlain) = _blocks(quoted, images);
      blocks.add('<blockquote>\n${inner.join('\n')}\n</blockquote>');
      plain.addAll([
        for (final t in innerPlain)
          if (t.isEmpty) '>' else '> $t',
      ]);
      continue;
    }
    if (_headingRe.firstMatch(line) case final heading?) {
      close();
      final (h, t) = _inline(heading[2]!, images);
      final level = heading[1]!.length;
      blocks.add('<h$level>$h</h$level>');
      plain.add(t);
      continue;
    }
    final bullet = _bulletRe.firstMatch(line);
    final number = bullet == null ? _numberRe.firstMatch(line) : null;
    final item = switch ((bullet, number)) {
      (final b?, _) => ('•', b[1]!, 'ul'),
      (_, final n?) => (n[1]!, n[2]!, 'ol'),
      _ => null,
    };
    if (item case (final marker, final body, final want)) {
      if (kind != want) {
        close();
        kind = want;
      }
      final (h, t) = _inline(body, images);
      items.add(h);
      plain.add('$marker $t');
      continue;
    }
    if (items.isNotEmpty) close();
    final (h, t) = _inline(line, images);
    para.add(h);
    if (!_imageOnlyRe.hasMatch(line)) plain.add(t);
  }
  close();
  return (blocks, plain);
}

/// The HTML blocks of [markdown], images resolved by [images] (the PDF
/// export's entry).
String htmlBody(String markdown, ImgSrc images) =>
    _blocks(markdown.split('\n'), images).$1.join('\n');

/// The mail for a draft; [load] finds a stored image.
Mail build(
  String to,
  String subject,
  String markdown,
  Loader load, {
  int maxBytes = maxAttachBytes,
}) {
  final images = _Images(load, maxBytes);
  final (blocks, plain) = _blocks(markdown.split('\n'), images.cid);
  final addresses = recipients(to);
  // Seen live: the connector attaches files by reference only to a mail that
  // names an address.
  if (images.attachments.isNotEmpty && addresses.isEmpty) {
    throw const MailError('no-recipient');
  }
  return Mail(
    to: addresses,
    subject: subject,
    text: plain.join('\n'),
    html: blocks.join('\n'),
    attachments: images.attachments,
  );
}
