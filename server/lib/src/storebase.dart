/// The data dir plumbing every store part shares: paths, meta file, history
/// log, change feed.
library;

import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:draft_studio_server/src/atomic.dart';
import 'package:draft_studio_server/src/clock.dart';
import 'package:draft_studio_server/src/env.dart';
import 'package:draft_studio_server/src/errors.dart';
import 'package:draft_studio_server/src/feed.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/proposals.dart' as proposals;
import 'package:path/path.dart' as p;

/// The phase only approval sets.
const approved = 'approved';
final _idRe = RegExp(r'^[a-z0-9]{6,32}$');

/// Who can write a mail field.
const authors = ['you', 'claude'];

/// Landings remembered per draft: a job replays only while it runs, so a short
/// tail is plenty.
const keepLanded = 50;

/// The id does not name a live draft.
class DraftNotFound extends KeyError {
  /// No draft has the id [message].
  const new([super.message]);
}

/// A save based on an older version than the stored one.
class StaleBase extends MessageError {
  /// The stored draft is [state].
  const new(this.state) : super('stale');

  /// The stored draft.
  final Json state;
}

/// $DRAFT_STUDIO_DATA, else $XDG_DATA_HOME/draft-studio, else ~/.local/share.
String defaultDataDir() {
  final explicit = getenv('DRAFT_STUDIO_DATA');
  if (explicit != null) return explicit;
  final base =
      getenv('XDG_DATA_HOME') ?? p.join(getenv('HOME')!, '.local/share');
  return p.join(base, 'draft-studio');
}

/// The text of the file [path], with `\n` line ends whatever it was written
/// with.
String readText(String path) =>
    File(path)
        .readAsStringSync()
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n');

/// Hex sha256 of a file's bytes as they are on disk (what the outbound hook
/// hashes).
String fileSha256(String path) =>
    '${sha256.convert(File(path).readAsBytesSync())}';

/// The draft as every read and save returns it; `approved` is checked against
/// the file again. `proposals` and `gone` are Claude's pending proposals and
/// how the last ones ended.
Json state(String path, Json meta, String text) => {
  'meta': meta,
  'text': text,
  'claude': meta['claude'],
  'approved':
      meta['phase'] == approved &&
      meta['approvedSha256'] == fileSha256(p.join(path, 'draft.md')),
  ...proposals.view(proposals.read(path)),
};

/// Whether two JSON values are equal.
bool sameJson(Object? a, Object? b) => switch ((a, b)) {
  (final List<Object?> x, final List<Object?> y) =>
    x.length == y.length &&
        Iterable<int>.generate(x.length).every((i) => sameJson(x[i], y[i])),
  (final Map<Object?, Object?> x, final Map<Object?, Object?> y) =>
    x.length == y.length &&
        x.keys.every((k) => y.containsKey(k) && sameJson(x[k], y[k])),
  _ => a == b,
};

/// Authorship ranges are sorted `[from, to]` int pairs with from < to.
List<List<int>> checkRanges(Object? value) {
  if (value is! List) throw const ValueError('claude ranges must be a list');
  return [
    for (final item in value)
      if (item case [final int from, final int to] when 0 <= from && from < to)
        [from, to]
      else
        throw ValueError('bad range $item'),
  ];
}

/// Copies the meta fields of a save [patch] into [meta] (validated); true when
/// any value changed.
bool applyFields(Json meta, Json patch) {
  var changed = false;
  void put(String key, Object? value, {required Object? given}) {
    changed |= !sameJson(given, meta[key]);
    meta[key] = value;
  }

  if (patch.containsKey('claude')) {
    final ranges = checkRanges(patch['claude']);
    put('claude', ranges, given: ranges);
  }
  for (final key in const ['to', 'subject', 'lang', 'brief', 'phase']) {
    if (patch.containsKey(key)) put(key, '${patch[key]}', given: patch[key]);
  }
  for (final key in const ['toAuthor', 'subjectAuthor']) {
    if (patch.containsKey(key)) {
      if (!authors.contains(patch[key])) {
        throw ValueError('$key must be one of $authors');
      }
      put(key, patch[key], given: patch[key]);
    }
  }
  if (patch.containsKey('intake')) {
    put('intake', patch['intake'], given: patch['intake']);
  }
  return changed;
}

/// The landed-job list with [job] added (the newest [keepLanded] kept).
List<Object?> withLanding(List<Object?> landed, String job) {
  final all = [...landed, job];
  return all.length <= keepLanded ? all : all.sublist(all.length - keepLanded);
}

/// Access to one data dir; every meta write tells the change feed.
class StoreBase {
  /// The store rooted at [root].
  new(this.root) {
    Directory(p.join(root, 'drafts')).createSync(recursive: true);
    Directory(p.join(root, 'trash')).createSync(recursive: true);
    Process.runSync('chmod', ['700', root]);
  }

  /// The data dir.
  final String root;

  /// Open editor tabs follow this: one bump per write of a draft.
  final feed = Feed();

  /// The folder of the draft [draftId].
  String dir(String draftId) {
    final path = p.join(root, 'drafts', draftId);
    if (!_idRe.hasMatch(draftId) ||
        !File(p.join(path, 'meta.json')).existsSync()) {
      throw DraftNotFound(draftId);
    }
    return path;
  }

  /// The meta file of the draft [draftId].
  Json meta(String draftId) =>
      jsonObject(File(p.join(dir(draftId), 'meta.json')).readAsStringSync());

  /// The one choke point of draft writes (saves, approval, asks, Gmail id): it
  /// bumps the feed.
  void putMeta(String draftId, Json meta) {
    meta['updated'] = now();
    writeText(p.join(dir(draftId), 'meta.json'), encodePretty(meta));
    feed.bump(draftId);
  }

  /// Whether the answer of the job [jobId] already landed on this draft, so a
  /// replay lands once.
  ///
  /// The mark is written in the same atomic write as the landing: a save with a
  /// job in meta.json, a proposal in proposals.json.
  bool landed(String draftId, String jobId) {
    final here = meta(draftId)['landed'] as List? ?? const [];
    final marks = proposals.read(dir(draftId))['landed'] as List? ?? const [];
    return here.contains(jobId) || marks.contains(jobId);
  }

  /// Adds [entry] to the history of the draft folder [path].
  void append(String path, Json entry) =>
      File(p.join(path, 'history.jsonl'))
          .writeAsStringSync('${encode(entry)}\n', mode: FileMode.append);
}
