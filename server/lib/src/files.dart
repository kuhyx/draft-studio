/// File responses: the built pages, locale catalogs and draft images (upload
/// and serve).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:draft_studio_server/src/api.dart';
import 'package:draft_studio_server/src/apiutil.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/store.dart';
import 'package:path/path.dart' as p;

final RegExp _locale = RegExp(r'^/locales/([A-Za-z-]{2,16})\.json$');

/// Base64 makes 4 bytes of 3; the rest is room for the name.
const int maxJsonBytes = maxAssetBytes * 4 ~/ 3 + 1024;

/// Stored names carry a content hash, so a name never changes meaning: cache
/// it for good.
const Map<String, String> assetHeaders = {
  'Cache-Control': 'private, max-age=31536000, immutable',
  'X-Content-Type-Options': 'nosniff',
  'Content-Security-Policy': "default-src 'none'; sandbox",
};

const _types = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript',
  '.mjs': 'text/javascript',
  '.json': 'application/json',
  '.webmanifest': 'application/manifest+json',
  '.wasm': 'application/wasm',
  '.css': 'text/css',
  '.txt': 'text/plain',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.ico': 'image/vnd.microsoft.icon',
  '.svg': 'image/svg+xml',
  '.ttf': 'font/ttf',
  '.otf': 'font/otf',
  '.woff2': 'font/woff2',
};

/// Bytes and Content-Type of a built page or locale file; null when there is
/// none.
(List<int>, String)? staticFile(Deps deps, String path) {
  if (path == '/version') {
    final body = utf8.encode(encode({'build': deps.build}));
    return (body, 'application/json; charset=utf-8');
  }
  final locale = _locale.firstMatch(path);
  final root = locale == null ? deps.dist : deps.locales;
  var name = locale == null
      ? path.replaceFirst(RegExp('^/+'), '')
      : '${locale[1]}.json';
  if (locale == null && path.endsWith('/')) name = '${name}index.html';
  // dart:io cuts a path at a NUL byte and would serve the file before it.
  if (name.contains('\u0000')) return null;
  final file = File(p.join(root, name));
  final List<int> data;
  try {
    if (!file.existsSync()) return null;
    // Both resolved: the folder may itself be a link that deploy swaps.
    final real = file.resolveSymbolicLinksSync();
    final base = Directory(root).resolveSymbolicLinksSync();
    if (!p.isWithin(base, real)) return null;
    data = file.readAsBytesSync();
  } on FileSystemException {
    return null;
  }
  final suffix = p.extension(file.path);
  final type = _types[suffix] ?? 'application/octet-stream';
  // The service worker carries the build id too: a new build is a new worker.
  if (suffix != '.html' && p.basename(file.path) != 'sw.js') {
    return (data, type);
  }
  final stamped = latin1.decode(data).replaceAll('__BUILD__', deps.build);
  return (latin1.encode(stamped), type);
}

/// (name, image bytes) of a JSON upload.
(String, List<int>) _unpacked(List<int> body) {
  try {
    final sent = jsonDecode(utf8.decode(body));
    if (sent case {'name': final Object? name, 'data': final String data}
        when RegExp(r'^[A-Za-z0-9+/]*={0,2}$').hasMatch(data)) {
      return ('$name', base64.decode(data));
    }
  } on FormatException {
    throw ApiError(400, 'bad-image');
  }
  throw ApiError(400, 'bad-image');
}

String _queryName(String query) {
  for (final pair in query.split('&')) {
    final at = pair.indexOf('=');
    if (at < 0 || at == pair.length - 1) continue;
    String decoded(String text) => Uri.decodeQueryComponent(
      text,
      encoding: const Utf8Codec(allowMalformed: true),
    );
    if (decoded(pair.substring(0, at)) == 'name') {
      return decoded(pair.substring(at + 1));
    }
  }
  return '';
}

/// Checks type and declared size before reading the body; the store sniffs
/// the bytes.
///
/// The body is the image itself, or JSON `{"name", "data": base64}`: the
/// phone's relay carries only text.
Future<Json> upload(Store store, String draftId, HttpRequest request) async {
  final header = request.headers[HttpHeaders.contentTypeHeader]?.first ?? '';
  final type = header.split(';').first.trim().toLowerCase();
  final isJson = type == 'application/json';
  if (!isJson && !type.startsWith('image/')) {
    throw ApiError(415, 'bad-image', close: true);
  }
  final declared = int.tryParse(
    request.headers.value(HttpHeaders.contentLengthHeader) ?? '',
  );
  if (declared == null) throw ApiError(411, 'no-length', close: true);
  if (declared > (isJson ? maxJsonBytes : maxAssetBytes)) {
    throw ApiError(413, 'too-large', close: true);
  }
  final body = BytesBuilder(copy: false);
  await request.forEach(body.add);
  var name = _queryName(request.uri.query);
  var data = body.takeBytes();
  if (isJson) {
    final (sent, bytes) = _unpacked(data);
    name = sent;
    data = Uint8List.fromList(bytes);
  }
  try {
    final stored = store.addAsset(draftId, name, data);
    return {'name': stored, 'md': '![](assets/$stored)'};
  } on AssetError catch (e) {
    throw ApiError(400, e.code);
  }
}
