/// Image assets of a draft: `drafts/<id>/assets/<name>`, referenced as
/// `![alt](assets/<name>)`.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:draft_studio_server/src/clock.dart';
import 'package:draft_studio_server/src/errors.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/storebase.dart';
import 'package:path/path.dart' as p;

/// The largest image the store takes.
const int maxAssetBytes = 10 * 1024 * 1024;

/// Sniffed type to served Content-Type. SVG is left out on purpose: it can
/// carry script.
const Map<String, String> imageTypes = {
  'png': 'image/png',
  'jpg': 'image/jpeg',
  'gif': 'image/gif',
  'webp': 'image/webp',
};

/// Extensions a client may keep for each sniffed type (the first is the
/// default).
const _exts = {
  'png': ['png'],
  'jpg': ['jpg', 'jpeg'],
  'gif': ['gif'],
  'webp': ['webp'],
};

/// Stored names: safe charset, no leading dot, an image extension. Every lookup
/// checks it.
final assetNameRe = RegExp(
  r'^[A-Za-z0-9][A-Za-z0-9_-]{0,79}\.(png|jpg|jpeg|gif|webp)$',
);
const _hashLen = 12;
const _stemMax = 60;

/// The name does not name a stored image of this draft.
class AssetNotFound extends KeyError {
  /// No image is called [message].
  const new([super.message]);
}

/// An upload the store refuses.
class AssetError extends ValueError {
  /// Refuses with the API error [code].
  const new(this.code) : super(code);

  /// The API error code.
  final String code;
}

bool _startsWith(List<int> data, List<int> magic, [int at = 0]) =>
    data.length >= at + magic.length &&
    Iterable<int>.generate(magic.length).every((i) => data[at + i] == magic[i]);

/// The image type from the magic bytes (png, jpg, gif, webp), else null.
String? sniffImage(List<int> data) {
  if (_startsWith(data, const [0x89, 0x50, 0x4E, 0x47, 13, 10, 26, 10])) {
    return 'png';
  }
  if (_startsWith(data, const [0xFF, 0xD8, 0xFF])) return 'jpg';
  if (_startsWith(data, 'GIF87a'.codeUnits) ||
      _startsWith(data, 'GIF89a'.codeUnits)) {
    return 'gif';
  }
  final webp =
      _startsWith(data, 'RIFF'.codeUnits) &&
      _startsWith(data, 'WEBP'.codeUnits, 8);
  return webp ? 'webp' : null;
}

/// `<safe stem>-<hash>.<ext>`: basename only; the extension is kept when it
/// matches the bytes.
String _assetName(String raw, String kind, String digest) {
  final base = raw.split(RegExp(r'[/\\]')).last;
  final dot = base.lastIndexOf('.');
  var (stem, ext) = dot < 0
      ? (base, '')
      : (base.substring(0, dot), base.substring(dot + 1).toLowerCase());
  if (!_exts[kind]!.contains(ext)) ext = _exts[kind]!.first;
  String trim(String text) => text.replaceAll(RegExp(r'^[-_]+|[-_]+$'), '');
  stem = trim(stem.replaceAll(RegExp('[^A-Za-z0-9_-]+'), '-'));
  if (stem.length > _stemMax) stem = trim(stem.substring(0, _stemMax));
  if (stem.isEmpty) stem = 'image';
  return '$stem-${digest.substring(0, _hashLen)}.$ext';
}

/// The files of [folder] with a stored image's name, by name; none when there
/// is no folder.
List<(String, File)> _named(String folder) {
  final dir = Directory(folder);
  if (!dir.existsSync()) return const [];
  return [
    for (final entry in dir.listSync())
      if (assetNameRe.hasMatch(p.basename(entry.path)) &&
          FileSystemEntity.isFileSync(entry.path))
        (p.basename(entry.path), File(entry.path)),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
}

bool _sameBytes(List<int> a, List<int> b) =>
    a.length == b.length &&
    Iterable<int>.generate(a.length).every((i) => a[i] == b[i]);

/// The image half of the store (`Store` adds the drafts).
class AssetStore extends StoreBase {
  /// The store rooted at the data dir.
  new(super.root);

  /// Stores image bytes under the draft; the same bytes return the name they
  /// already have.
  ///
  /// Not a text version: the markdown reference is plain text, so history
  /// covers it.
  String addAsset(String draftId, String name, List<int> data) {
    if (data.length > maxAssetBytes) throw const AssetError('too-large');
    final kind = sniffImage(data);
    if (kind == null) throw const AssetError('bad-image');
    final digest = '${sha256.convert(data)}';
    final draft = dir(draftId);
    final folder = p.join(draft, 'assets');
    Directory(folder).createSync();
    final mark = '-${digest.substring(0, _hashLen)}.';
    for (final (old, file) in _named(folder)) {
      if (old.contains(mark) && _sameBytes(file.readAsBytesSync(), data)) {
        return old;
      }
    }
    var stored = _assetName(name, kind, digest);
    // A short-hash clash with other bytes: never overwrite.
    if (File(p.join(folder, stored)).existsSync()) {
      stored = '$digest.${_exts[kind]!.first}';
    }
    File(p.join(folder, '.$stored.tmp'))
      ..writeAsBytesSync(data)
      ..renameSync(p.join(folder, stored));
    append(draft, {'ts': now(), 'type': 'asset', 'name': stored});
    return stored;
  }

  /// The bytes and Content-Type of one image; the type is sniffed again, never
  /// trusted from the name.
  (Uint8List, String) asset(String draftId, String name) {
    final folder = p.join(dir(draftId), 'assets');
    if (!assetNameRe.hasMatch(name)) throw AssetNotFound(name);
    final Uint8List data;
    try {
      // A link that leads out of the folder is not an asset.
      final real = File(p.join(folder, name)).resolveSymbolicLinksSync();
      final home = Directory(folder).resolveSymbolicLinksSync();
      if (!p.isWithin(home, real)) throw AssetNotFound(name);
      data = File(real).readAsBytesSync();
    } on FileSystemException {
      throw AssetNotFound(name);
    }
    final kind = sniffImage(data);
    if (kind == null) throw AssetNotFound(name);
    return (data, imageTypes[kind]!);
  }

  /// The stored images of a draft (name, size, type), by name.
  List<Json> listAssets(String draftId) {
    final out = <Json>[];
    for (final (name, file) in _named(p.join(dir(draftId), 'assets'))) {
      final open = file.openSync();
      final kind = sniffImage(open.readSync(16));
      final size = open.lengthSync();
      open.closeSync();
      if (kind != null) {
        out.add({'name': name, 'size': size, 'type': imageTypes[kind]});
      }
    }
    return out;
  }
}
