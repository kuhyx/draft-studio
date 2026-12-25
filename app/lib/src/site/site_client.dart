/// The server's routes, answered in the page over the visitor's own drafts.
library;

// The server package has no public library; the demo shares its pure modules.
// ignore_for_file: implementation_imports

import 'dart:convert';
import 'dart:typed_data';

import 'package:draft_studio_app/src/site/site_claude.dart';
import 'package:draft_studio_app/src/site/site_drafts.dart';
import 'package:draft_studio_server/src/assets.dart'
    show assetNameRe, maxAssetBytes, sniffImage;
import 'package:draft_studio_server/src/errors.dart';
import 'package:draft_studio_server/src/export.dart' as exporter;
import 'package:draft_studio_server/src/json.dart';
import 'package:http/http.dart' as http;

/// The SHA-256 of [bytes] in hex.
typedef Digest = Future<String> Function(Uint8List bytes);

/// Keys of drafts that an app opens: `<app>/<draft>`, as on the server.
final _key = RegExp(r'^[a-z0-9_.-]{1,60}/[A-Za-z0-9_.-]{1,60}$');

const _types = {
  'png': 'image/png',
  'jpg': 'image/jpeg',
  'gif': 'image/gif',
  'webp': 'image/webp',
};

/// An [http.Client] that is the whole server of the demo.
class SiteClient extends http.BaseClient {
  /// Answers from [drafts] and [claude]. Only the word files are fetched,
  /// through [files].
  new({
    required this.drafts,
    required this.claude,
    required this.files,
    required this.digest,
    required this.newId,
    required this.build,
  });

  /// The visitor's drafts.
  final SiteDrafts drafts;

  /// The chatbot steps.
  final SiteClaude claude;

  /// Fetches the site's own static files.
  final http.Client files;

  /// Names uploaded pictures.
  final Digest digest;

  /// A new draft id, 12 hex digits.
  final String Function() newId;

  /// The build id of the page.
  final String build;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = request.url.path;
    // Relative, so the files are found under the site's base path.
    if (path.startsWith('/locales/')) {
      return await files.send(
        http.Request('GET', Uri.parse(path.substring(1))),
      );
    }
    final sent = await request.finalize().toBytes();
    try {
      final body = sent.isEmpty ? <String, Object?>{} : _parse(sent);
      return await _route(request.method, request.url.pathSegments, body);
    } on SiteError catch (e) {
      return _json({'error': e.code, 'state': ?e.state}, e.status);
    } on MessageError {
      // The shared rules refuse a malformed patch or key this way.
      return _json({'error': 'bad-request'}, 400);
    }
  }

  /// The title and the printable page of the approved draft [id].
  Future<(String, String)> printable(String id) async {
    final record = await drafts.read(id);
    final meta = record['meta']! as Json;
    if (meta['phase'] != 'approved') {
      throw const SiteError('bad-phase', status: 409);
    }
    final pictures = {
      for (final name in await drafts.assets(id))
        name: await _picture(id, name),
    };
    final text = record['text']! as String;
    final title = exporter.titleOf(meta, text);
    return (
      title,
      exporter.document(
        title,
        meta['lang']! as String,
        text,
        (name) => pictures[name]!,
      ),
    );
  }

  Future<http.StreamedResponse> _route(
    String method,
    List<String> path,
    Json body,
  ) async {
    switch ((method, path)) {
      case ('GET', ['version'] || ['api', 'version']):
        return _json({'build': build});
      case ('GET', ['api', 'locales']):
        return _json({
          'locales': ['en', 'pl'],
        });
      case ('GET', ['api', 'drafts']):
        return _json({'drafts': await drafts.list()});
      case ('POST', ['api', 'drafts']):
        return _json(await drafts.create(newId(), body['kind']));
      case ('POST', ['api', 'open']):
        return _json({...await _open(body), 'holds': <Object?>[]});
      case ('GET', ['api', 'drafts', final id]):
        return _json(stateOf(await drafts.read(id)));
      case ('GET', ['api', 'drafts', final id, 'history']):
        return _json({'versions': (await drafts.read(id))['history']});
      case ('GET', ['api', 'drafts', final id, 'held']):
        await drafts.read(id);
        return _json({'held': <Object?>[], 'released': <Object?>[]});
      case ('GET', ['api', 'drafts', final id, 'assets', final name]):
        await drafts.read(id);
        final (bytes, mime) = await _picture(id, name);
        return _bytes(bytes, mime, 200);
      case ('POST', ['api', 'drafts', final id, final action]):
        return _json(await _act(id, action, body));
      // Nothing here can take a screenshot, print to a file or reach Gmail.
      case _
          when path.contains('captures') ||
              path.contains('held') ||
              path.lastOrNull == 'export.pdf':
        throw const SiteError('server', status: 501);
      case _:
        throw const SiteError('not-found', status: 404);
    }
  }

  Future<Json> _act(String id, String action, Json body) async {
    switch (action) {
      case 'save':
        return await drafts.save(id, body);
      case 'brief':
        return await claude.brief(id, body);
      case 'intake':
        return await claude.intake(id, body);
      case 'ask':
        return await claude.ask(id, body);
      case 'propose':
        return await claude.propose(id, body);
      case 'approve':
        return await drafts.approve(id, body['text']);
      case 'unapprove':
        return await drafts.unapprove(id);
      case 'restore':
        return await drafts.restore(id, body['v']);
      case 'delete':
        await drafts.remove(id);
        return {'ok': true};
      case 'assets':
        return await _upload(id, body);
      case 'held' when !body.containsKey('retry'):
        await drafts.read(id);
        return {'ok': true};
      case 'held' || 'gmail':
        throw const SiteError('server', status: 501);
      default:
        throw const SiteError('not-found', status: 404);
    }
  }

  /// The draft that [body] names by id or key; a new key makes a draft.
  Future<Json> _open(Json body) async {
    if (body['id'] case final String id) return stateOf(await drafts.read(id));
    final wanted = body['key'];
    if (wanted is! String || !_key.hasMatch(wanted)) {
      throw const SiteError('bad-key');
    }
    for (final meta in await drafts.list()) {
      if (meta['key'] == wanted) {
        return stateOf(await drafts.read(meta['id']! as String));
      }
    }
    final fields = <String, Object?>{
      for (final name in ['to', 'subject', 'lang', 'brief', 'text'])
        name: body[name] ?? '',
    };
    if (!fields.values.every((value) => value is String)) {
      throw const SiteError('bad-open');
    }
    final id = newId();
    await drafts.create(id, body['kind']);
    final size = (fields['text']! as String).length;
    return await drafts.change(id, (r) {
      drafts.apply(r, {
        ...fields,
        // The app's words, not the visitor's: tinted until he edits.
        'claude': [
          if (size > 0) [0, size],
        ],
        'toAuthor': 'claude',
        'phase': 'editing',
      }, 'edit');
      (r['meta']! as Json)['key'] = wanted;
      return stateOf(r);
    });
  }

  Future<Json> _upload(String id, Json body) async {
    final data = body['data'];
    if (data is! String) throw const SiteError('bad-image');
    final Uint8List bytes;
    try {
      bytes = base64Decode(data);
    } on FormatException {
      throw const SiteError('bad-image');
    }
    if (bytes.length > maxAssetBytes) {
      throw const SiteError('too-large', status: 413);
    }
    final kind = sniffImage(bytes);
    if (kind == null) throw const SiteError('bad-image');
    final name = _assetName('${body['name'] ?? ''}', kind, await digest(bytes));
    await drafts.read(id);
    await drafts.store.put(
      assetKey(id, name),
      'data:${_types[kind]};base64,$data',
    );
    return {'name': name, 'md': '![](assets/$name)'};
  }

  Future<(Uint8List, String)> _picture(String id, String name) async {
    final url = assetNameRe.hasMatch(name)
        ? await drafts.store.get(assetKey(id, name))
        : null;
    if (url is! String) throw const SiteError('not-found', status: 404);
    final data = UriData.parse(url);
    return (data.contentAsBytes(), data.mimeType);
  }

  Json _parse(Uint8List sent) {
    try {
      if (jsonDecode(utf8.decode(sent)) case final Json body) return body;
    } on FormatException {
      // Falls through to the refusal.
    }
    throw const SiteError('bad-json');
  }

  http.StreamedResponse _json(Object? value, [int status = 200]) => _bytes(
    utf8.encode(jsonEncode(value)),
    'application/json; charset=utf-8',
    status,
  );

  http.StreamedResponse _bytes(List<int> bytes, String type, int status) =>
      http.StreamedResponse(
        Stream.value(bytes),
        status,
        contentLength: bytes.length,
        headers: {'content-type': type},
      );
}

/// The server's picture names: `<safe stem>-<hash>.<ext>`, keeping the given
/// extension when it matches the bytes.
String _assetName(String raw, String kind, String digest) {
  final base = raw.split(RegExp(r'[/\\]')).last;
  final dot = base.lastIndexOf('.');
  var (stem, ext) = dot < 0
      ? (base, '')
      : (base.substring(0, dot), base.substring(dot + 1).toLowerCase());
  if (ext != kind && !(kind == 'jpg' && ext == 'jpeg')) ext = kind;
  String trim(String text) => text.replaceAll(RegExp(r'^[-_]+|[-_]+$'), '');
  stem = trim(stem.replaceAll(RegExp('[^A-Za-z0-9_-]+'), '-'));
  if (stem.length > 60) stem = trim(stem.substring(0, 60));
  if (stem.isEmpty) stem = 'image';
  return '$stem-${digest.substring(0, 12)}.$ext';
}
