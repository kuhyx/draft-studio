/// Python's `urllib.parse`, as far as the capture code uses it. `Uri` rewrites
/// what it reads (case, escapes, ports), and the guard and the grants must
/// compare the URL exactly as Python does.
library;

import 'dart:convert';
import 'dart:io';

import 'package:draft_studio_server/src/errors.dart';

/// The parts of a URL; a missing part is empty.
typedef SplitUrl = ({
  String scheme,
  String netloc,
  String path,
  String query,
  String fragment,
});

final _lead = RegExp(r'^[\x00-\x20]+');
final _unsafe = RegExp(r'[\t\r\n]');
final _scheme = RegExp(r'^[a-zA-Z][a-zA-Z0-9+\-.]*$');
final _future = RegExp(r'^[vV][a-fA-F0-9]+\.[^\n]+$');

/// The non-ASCII characters whose NFKC form holds one of `/?#@:` (Unicode 17);
/// in a host they would read as a different URL once normalized.
final _lookalikes = RegExp(
  r'[\u2047-\u2049\u2100\u2101\u2105\u2106\u2a74\ufe13\ufe16\ufe55\ufe56'
  r'\ufe5f\ufe6b\uff03\uff0f\uff1a\uff1f\uff20]',
);

/// `text` around the first [separator]: (before, found, after).
(String, bool, String) _partition(String text, String separator) {
  final i = text.indexOf(separator);
  return i < 0
      ? (text, false, '')
      : (text.substring(0, i), true, text.substring(i + 1));
}

String _hostPart(String netloc) =>
    netloc.substring(netloc.lastIndexOf('@') + 1);

void _checkBracketedHost(String host) {
  if (host.startsWith('v') || host.startsWith('V')) {
    if (!_future.hasMatch(host)) {
      throw const ValueError('IPvFuture address is invalid');
    }
    return;
  }
  final (address, zoned, zone) = _partition(host, '%');
  final parsed = InternetAddress.tryParse(address);
  if (parsed?.type != InternetAddressType.IPv6 ||
      (zoned && (zone.isEmpty || zone.contains('%')))) {
    throw const ValueError('Invalid IPv6 URL');
  }
}

void _checkBrackets(String netloc) {
  final open = netloc.contains('[');
  if (open != netloc.contains(']')) {
    throw const ValueError('Invalid IPv6 URL');
  }
  if (!open) return;
  final hostAndPort = _hostPart(netloc);
  final (before, bracketed, after) = _partition(hostAndPort, '[');
  if (!bracketed) return _checkBracketedHost(_partition(hostAndPort, ':').$1);
  final (host, _, port) = _partition(after, ']');
  if (before.isNotEmpty || (port.isNotEmpty && !port.startsWith(':'))) {
    throw const ValueError('Invalid IPv6 URL');
  }
  _checkBracketedHost(host);
}

/// Python's `urlsplit`; [ValueError] where it raises.
SplitUrl urlsplit(String url) {
  var rest = url.replaceFirst(_lead, '').replaceAll(_unsafe, '');
  var scheme = '';
  var netloc = '';
  var query = '';
  var fragment = '';
  final colon = rest.indexOf(':');
  if (colon > 0 && _scheme.hasMatch(rest.substring(0, colon))) {
    scheme = rest.substring(0, colon).toLowerCase();
    rest = rest.substring(colon + 1);
  }
  if (rest.startsWith('//')) {
    var end = rest.indexOf(RegExp('[/?#]'), 2);
    if (end < 0) end = rest.length;
    netloc = rest.substring(2, end);
    rest = rest.substring(end);
    _checkBrackets(netloc);
  }
  final hash = rest.indexOf('#');
  if (hash >= 0) {
    fragment = rest.substring(hash + 1);
    rest = rest.substring(0, hash);
  }
  final mark = rest.indexOf('?');
  if (mark >= 0) {
    query = rest.substring(mark + 1);
    rest = rest.substring(0, mark);
  }
  if (_lookalikes.hasMatch(netloc)) {
    throw ValueError(
      "netloc '$netloc' contains invalid characters under NFKC normalization",
    );
  }
  return (
    scheme: scheme,
    netloc: netloc,
    path: rest,
    query: query,
    fragment: fragment,
  );
}

/// A capital sigma that ends a word, which Python lowers to "ς".
final _finalSigma = RegExp(
  r'(?<=\p{Cased}\p{Case_Ignorable}*)Σ(?!\p{Case_Ignorable}*\p{Cased})',
  unicode: true,
);

/// Python's `str.lower`: Dart drops the dot of "İ" and knows no final sigma.
String _lower(String text) =>
    text.replaceAll(_finalSigma, 'ς').replaceAll('İ', 'i̇').toLowerCase();

/// Python's `.hostname`: lowercased (but for an IPv6 zone), or null.
String? hostname(SplitUrl url) {
  final hostAndPort = _hostPart(url.netloc);
  final (_, bracketed, after) = _partition(hostAndPort, '[');
  final host = bracketed
      ? _partition(after, ']').$1
      : _partition(hostAndPort, ':').$1;
  if (host.isEmpty) return null;
  final (name, zoned, zone) = _partition(host, '%');
  return '${_lower(name)}${zoned ? '%$zone' : ''}';
}

const _usesNetloc = {
  '', 'ftp', 'http', 'gopher', 'nntp', 'telnet', 'imap', 'file', 'wais', //
  'mms', 'https', 'shttp', 'snews', 'prospero', 'rtsp', 'rtspu', 'rsync',
  'svn', 'svn+ssh', 'sftp', 'nfs', 'git', 'git+ssh', 'ws', 'wss',
  'itms-services',
};

/// Python's `urlunsplit`: empty parts are left out.
String urlunsplit(SplitUrl url) {
  var out = url.path;
  final slashed =
      url.netloc.isNotEmpty ||
      (url.scheme.isNotEmpty &&
          _usesNetloc.contains(url.scheme) &&
          (out.isEmpty || out.startsWith('/')));
  if (slashed) {
    if (out.isNotEmpty && !out.startsWith('/')) out = '/$out';
    out = '//${url.netloc}$out';
  } else if (out.startsWith('//')) {
    out = '//$out';
  }
  if (url.scheme.isNotEmpty) out = '${url.scheme}:$out';
  if (url.query.isNotEmpty) out = '$out?${url.query}';
  if (url.fragment.isNotEmpty) out = '$out#${url.fragment}';
  return out;
}

final _asciiRun = RegExp('[\u0000-\u007f]+');
final RegExp _hexPair = RegExp('^[0-9a-fA-F]{2}');

List<int> _unquoteBytes(String ascii) {
  final bits = ascii.split('%');
  return [
    ...bits.first.codeUnits,
    for (final bit in bits.skip(1))
      if (_hexPair.hasMatch(bit)) ...[
        int.parse(bit.substring(0, 2), radix: 16),
        ...bit.codeUnits.skip(2),
      ] else ...[
        0x25,
        ...bit.codeUnits,
      ],
  ];
}

String _decode(List<int> bytes, {required bool strict}) {
  final text = Utf8Decoder(allowMalformed: !strict).convert(bytes);
  // Dart's decoder drops a leading byte order mark, Python's keeps it.
  final marked =
      bytes.length >= 3 &&
      bytes[0] == 0xef &&
      bytes[1] == 0xbb &&
      bytes[2] == 0xbf;
  return marked ? '\ufeff$text' : text;
}

String _unquote(String text, {required bool strict}) => text
    .replaceAll('+', ' ')
    .splitMapJoin(
      _asciiRun,
      onMatch: (m) => _decode(_unquoteBytes(m[0]!), strict: strict),
    );

/// Python's `unquote_plus`, but null where the escapes are not UTF-8: Python
/// puts U+FFFD there, which makes different texts equal.
String? unquotePlusStrict(String text) {
  try {
    return _unquote(text, strict: true);
  } on FormatException {
    return null;
  }
}

/// The (name, value) pieces of a query, still quoted; empty pieces are skipped.
List<(String, String)> splitQuery(String query) => [
  for (final piece in query.split('&'))
    if (piece.isNotEmpty)
      if (_partition(piece, '=') case (final name, _, final value))
        (name, value),
];

/// Python's `parse_qsl`.
List<(String, String)> parseQsl(String query, {bool keepBlankValues = false}) =>
    [
      for (final (name, value) in splitQuery(query))
        if (keepBlankValues || value.isNotEmpty)
          (_unquote(name, strict: false), _unquote(value, strict: false)),
    ];

const _alwaysSafe =
    'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_.-~';

/// Python's `quote_plus`.
String quotePlus(String text, {String safe = ''}) => utf8.encode(text).map((b) {
  final char = String.fromCharCode(b);
  if (b == 0x20) return '+';
  if (b < 0x80 && (_alwaysSafe.contains(char) || safe.contains(char))) {
    return char;
  }
  return '%${b.toRadixString(16).toUpperCase().padLeft(2, '0')}';
}).join();

/// Python's `urlencode` of pairs.
String urlencode(List<(String, String)> pairs, {String safe = ''}) => [
  for (final (name, value) in pairs)
    '${quotePlus(name, safe: safe)}=${quotePlus(value, safe: safe)}',
].join('&');
