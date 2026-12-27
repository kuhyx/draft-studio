/// On-disk drafts: markdown autosave, append-only history, trash.
///
/// Layout under the data dir (never inside the repo):
///
///     drafts/<id>/draft.md       current text (plain markdown)
///     drafts/<id>/meta.json      kind, language, mail fields, intake, asks,
///                                authorship
///     drafts/<id>/history.jsonl  one line per version or event, never pruned
///     drafts/<id>/assets/<name>  images the draft references
///     trash/<id>-<stamp>/        deleted drafts, moved here, never removed
library;

import 'dart:io';

import 'package:draft_studio_server/src/assets.dart';
import 'package:draft_studio_server/src/atomic.dart';
import 'package:draft_studio_server/src/clock.dart';
import 'package:draft_studio_server/src/errors.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/proposals.dart' as proposals;
import 'package:draft_studio_server/src/storebase.dart';
import 'package:path/path.dart' as p;

// Callers import the whole store API from here.
export 'package:draft_studio_server/src/assets.dart';
export 'package:draft_studio_server/src/storebase.dart';

/// The kinds of draft.
const kinds = ['mail', 'text'];

/// Phases: brief, intake, then editing and approved, back and forth. Only
/// approval sets [approved]; a content change ([contentKeys]) moves it back.
const editing = 'editing';

/// The fields whose change ends an approval.
const contentKeys = ['text', 'to', 'subject'];

String _stamp(DateTime at) {
  String two(int n) => '$n'.padLeft(2, '0');
  return '${at.year}${two(at.month)}${two(at.day)}'
      'T${two(at.hour)}${two(at.minute)}${two(at.second)}';
}

/// The draft store rooted at one data dir.
class Store extends AssetStore {
  /// The store rooted at the data dir.
  new(super.root);

  /// Makes an empty draft of kind mail or text.
  Json create(String kind) {
    if (!kinds.contains(kind)) throw ValueError('kind must be one of $kinds');
    final draftId = tokenHex(6);
    final path = p.join(root, 'drafts', draftId);
    Directory(path).createSync();
    final meta = <String, Object?>{
      'id': draftId,
      'kind': kind,
      'lang': '',
      'to': '',
      'subject': '',
      'toAuthor': 'you',
      'subjectAuthor': 'claude',
      'gmailDraftId': '',
      'brief': '',
      'intake': <Object?>[],
      'phase': 'brief',
      'asks': <Object?>[],
      'claude': <Object?>[],
      'version': 0,
      'created': now(),
    };
    File(p.join(path, 'draft.md')).writeAsStringSync('');
    File(p.join(path, 'meta.json')).writeAsStringSync('{}');
    putMeta(draftId, meta);
    append(path, {
      'v': 0,
      'ts': now(),
      'type': 'create',
      'text': '',
      'claude': <Object?>[],
    });
    return meta;
  }

  /// The live drafts, newest first; unreadable ones are skipped.
  List<Json> listDrafts() {
    final out = <Json>[];
    for (final entry in Directory(p.join(root, 'drafts')).listSync()) {
      try {
        final found = meta(p.basename(entry.path));
        final text = readText(p.join(entry.path, 'draft.md'));
        final preview = String.fromCharCodes(text.runes.take(120));
        out.add({...found, 'preview': preview});
      } on DraftNotFound {
        continue;
      } on FormatException {
        continue;
      } on FileSystemException {
        // Text that is not UTF-8 ends up here.
        continue;
      }
    }
    return out
      ..sort((a, b) => (b['updated']! as num).compareTo(a['updated']! as num));
  }

  /// The meta, the current text and the ranges Claude wrote.
  Json get(String draftId) {
    final path = dir(draftId);
    return state(path, meta(draftId), readText(p.join(path, 'draft.md')));
  }

  /// Autosave: applies text, authorship and fields; appends a version when
  /// anything changed.
  ///
  /// [base] is the version the editor's text grew from. An older one throws
  /// [StaleBase] (the tab rebases and saves again); null keeps last-write-wins
  /// for scripts. [remap] carries the pending proposals through the text change
  /// (false: the caller already did). [job] is the job whose answer this save
  /// lands: it goes into the same atomic meta write as the change, so a crash
  /// cannot split them, and a job that landed already saves nothing.
  Json save(
    String draftId,
    Json patch, {
    String kind = 'edit',
    int? base,
    bool remap = true,
    String? job,
  }) {
    final path = dir(draftId);
    final found = meta(draftId);
    var text = readText(p.join(path, 'draft.md'));
    if (job != null && landed(draftId, job)) return state(path, found, text);
    if (base != null && base != found['version']) {
      throw StaleBase(state(path, found, text));
    }
    if (patch['phase'] == approved) {
      throw const ValueError('approve through approval, never a save');
    }
    final before = {
      'text': text,
      'to': found['to'],
      'subject': found['subject'],
    };
    final old = text;
    var changed = false;
    if (patch.containsKey('text')) {
      final given = patch['text'];
      if (given is! String) throw const ValueError('text must be a string');
      changed = given != text;
      text = given;
    }
    if (applyFields(found, patch)) changed = true;
    final content = contentKeys.any(
      (key) => patch.containsKey(key) && patch[key] != before[key],
    );
    if (content && found['phase'] == approved) found['phase'] = editing;
    if (found['phase'] != approved) found.remove('approvedSha256');
    if (patch.containsKey('by')) found['by'] = patch['by'];
    if (found['by'] == null || (found['claude'] as List?)?.isEmpty != false) {
      found.remove('by');
    }
    if (job != null) {
      found['landed'] = withLanding(found['landed'] as List? ?? const [], job);
      changed = true;
    }
    final pending = proposals.read(path);
    var mapped = remap ? proposals.remap(pending, old, text) : pending;
    // An undo or redo in the editor brought proposals back or dropped them.
    mapped = proposals.dropped(
      proposals.revived(mapped, patch['revive'] ?? const <Object?>[], text),
      patch['drop'] ?? const <Object?>[],
    );
    final moved = !identical(mapped, pending);
    if (moved) proposals.write(path, mapped);
    if (!changed) {
      if (moved) feed.bump(draftId);
      return state(path, found, text);
    }
    found['version'] = (found['version']! as int) + 1;
    writeText(p.join(path, 'draft.md'), text);
    putMeta(draftId, found);
    append(path, {
      'v': found['version'],
      'ts': now(),
      'type': kind,
      'text': text,
      'claude': found['claude'],
      'to': found['to'],
      'subject': found['subject'],
      'toAuthor': found['toAuthor'],
      'subjectAuthor': found['subjectAuthor'],
    });
    return state(path, found, text);
  }

  /// Sets meta the server owns (the Gmail draft id) without a text version.
  Json updateMeta(String draftId, Json fields) {
    final found = meta(draftId)..addAll(fields);
    putMeta(draftId, found);
    return found;
  }

  /// Every version and event, oldest first.
  List<Json> history(String draftId) => [
    // Only `\n` ends a line: a text may hold U+2028.
    for (final line in File(
      p.join(dir(draftId), 'history.jsonl'),
    ).readAsStringSync().split('\n'))
      if (line.trim().isNotEmpty) jsonObject(line),
  ];

  /// Brings back version [version] as a new version, so the restore itself can
  /// be undone.
  Json restore(String draftId, int version) {
    final old = history(draftId)
        .where((h) => h['v'] == version && h.containsKey('text'))
        .lastOrNull;
    if (old == null) throw KeyError('$version');
    final patch = {
      for (final key in const [
        'text',
        'claude',
        'to',
        'subject',
        'toAuthor',
        'subjectAuthor',
      ])
        if (old.containsKey(key)) key: old[key],
    };
    final restored = save(draftId, patch, kind: 'restore');
    final entries = history(draftId);
    // Mark the source version on the restore entry (rewrites the last line).
    final last = entries.last;
    if (last['type'] == 'restore') {
      last['from'] = version;
      writeText(
        p.join(dir(draftId), 'history.jsonl'),
        '${entries.map(encode).join('\n')}\n',
      );
    }
    return restored;
  }

  /// Records an "ask" answer in the meta (side panel) and the history. The text
  /// stays.
  Json addAsk(String draftId, Json ask) {
    final found = meta(draftId);
    final asks = found['asks']! as List;
    final job = ask['job'];
    if (job != null && job != '') {
      // A replayed job lands its answer once.
      final known = asks.cast<Json>().where((a) => a['job'] == job).firstOrNull;
      if (known != null) return known;
    }
    final entry = {...ask, 'ts': now()};
    asks.add(entry);
    putMeta(draftId, found);
    append(dir(draftId), {'type': 'ask', ...entry});
    return entry;
  }

  /// Appends an event that is no version (intake round, Claude call, Gmail
  /// upsert).
  void log(String draftId, Json entry) =>
      append(dir(draftId), {'ts': now(), ...entry});

  /// Moves the draft folder, assets included, to the trash; nothing is
  /// hard-deleted.
  void delete(String draftId) {
    final stamp = _stamp(DateTime.now());
    Directory(dir(draftId))
        .renameSync(p.join(root, 'trash', '$draftId-$stamp'));
    feed.bump(draftId);
  }
}
