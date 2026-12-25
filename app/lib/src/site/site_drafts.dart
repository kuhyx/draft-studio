/// The demo's drafts and the rules for changing one: what the server's
/// store does, over the visitor's browser.
library;

// The server package has no public library; the demo shares its pure modules.
// ignore_for_file: implementation_imports

import 'package:draft_studio_app/src/site/site_store.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/links.dart' show missingAssets;
import 'package:draft_studio_server/src/proposals.dart' as proposals;
import 'package:draft_studio_server/src/storebase.dart'
    show applyFields, sameJson;

/// A refusal, in the words the page knows.
class SiteError implements Exception {
  /// Refuses with [code] and the HTTP [status]; a stale save sends [state].
  const new(this.code, {this.status = 400, this.state});

  /// The `error` of the answer.
  final String code;

  /// The HTTP status of the answer.
  final int status;

  /// The state the page missed, on a stale save.
  final Json? state;
}

/// The key of the record of the draft [id].
String draftKey(String id) => 'draft:$id';

/// The key of the picture [name] of the draft [id].
String assetKey(String id, String name) => 'asset:$id/$name';

/// The page's view of the record [r].
Json stateOf(Json r) {
  final meta = r['meta']! as Json;
  final prop = r['prop']! as Json;
  return {
    'meta': meta,
    'text': r['text'],
    'claude': meta['claude'],
    'approved': meta['phase'] == 'approved',
    'proposals': prop['list'],
    'gone': prop['gone'],
  };
}

/// The start of [text] for the list: each image as its caption.
String previewOf(String text) {
  final plain = text
      .replaceAllMapped(RegExp(r'!\[([^\]]*)\]\([^)]*\)'), (m) => m[1]!)
      .trimLeft();
  return plain.length <= 120 ? plain : plain.substring(0, 120);
}

/// The fields a history entry keeps, and a restore puts back.
const _versioned = ['claude', 'to', 'subject', 'toAuthor', 'subjectAuthor'];

/// The drafts in a [SiteStore].
class SiteDrafts {
  /// Drafts in [store]. An empty store gets the record [sample] makes.
  new(
    this.store, {
    required this.now,
    required this.changed,
    required this.sample,
  });

  /// Where the records are.
  final SiteStore store;

  /// Seconds since 1970.
  final double Function() now;

  /// Told after every write of a draft.
  final void Function(String id) changed;

  /// The first draft of a new visitor.
  final Json Function(double ts) sample;

  late final Future<void> _seeded = store.locked(() async {
    if (await store.get('seeded') == true) return;
    final record = sample(now());
    await store.put(
      draftKey((record['meta']! as Json)['id']! as String),
      record,
    );
    await store.put('seeded', true);
  });

  /// The record of the draft [id].
  Future<Json> read(String id) async {
    await _seeded;
    return switch (await store.get(draftKey(id))) {
      final Json record => record,
      _ => throw const SiteError('not-found', status: 404),
    };
  }

  /// One read-change-write of the draft [id]; [work] changes the record.
  Future<T> change<T>(String id, T Function(Json record) work) async {
    await _seeded;
    final out = await store.locked(() async {
      final record = await read(id);
      final result = work(record);
      (record['meta']! as Json)['updated'] = now();
      await store.put(draftKey(id), record);
      return result;
    });
    changed(id);
    return out;
  }

  /// All drafts, newest first, each with a preview of its text.
  Future<List<Json>> list() async {
    await _seeded;
    final found = <Json>[];
    for (final key in await store.list('draft:')) {
      if (await store.get(key) case final Json record) {
        found.add({
          ...record['meta']! as Json,
          'preview': previewOf(record['text']! as String),
        });
      }
    }
    double updated(Json meta) => (meta['updated']! as num).toDouble();
    return found..sort((a, b) => updated(b).compareTo(updated(a)));
  }

  /// A new empty draft under [id]; [kind] is `mail` or `text`.
  Future<Json> create(String id, Object? kind) async {
    if (kind != 'mail' && kind != 'text') throw const SiteError('bad-kind');
    await _seeded;
    final meta = newMeta(id, kind! as String, now());
    await store.put(draftKey(id), newRecord(meta, now()));
    changed(id);
    return meta;
  }

  /// Moves the draft [id] to the trash.
  Future<void> remove(String id) async {
    await store.locked(() async {
      await store.put('trash:$id', await read(id));
      await store.delete(draftKey(id));
    });
    changed(id);
  }

  /// Applies [patch] to the draft [id], which the page saw at `base`.
  Future<Json> save(String id, Json patch) =>
      change(id, (r) => apply(r, patch, 'edit'));

  /// Saves the text of version [number] as the newest one.
  Future<Json> restore(String id, Object? number) => change(id, (r) {
    final history = r['history']! as List<Object?>;
    final old = history.cast<Json>().lastWhere(
      (h) => h['v'] == number && h['text'] is String,
      orElse: () => throw const SiteError('no-version', status: 404),
    );
    final versions = history.length;
    final state = apply(r, {
      for (final key in ['text', ..._versioned])
        if (old.containsKey(key)) key: old[key],
    }, 'restore');
    if (history.length > versions) (history.last! as Json)['from'] = number;
    return state;
  });

  /// Marks the draft [id] as fit to send, if [text] is still its text.
  Future<Json> approve(String id, Object? text) async {
    final stored = await assets(id);
    return await change(id, (r) {
      final meta = r['meta']! as Json;
      if (meta['phase'] != 'editing' && meta['phase'] != 'approved') {
        throw const SiteError('bad-phase', status: 409);
      }
      if (text is! String || r['text'] != text) {
        throw SiteError('stale', status: 409, state: stateOf(r));
      }
      if (missingAssets(text, stored).isNotEmpty) {
        throw const SiteError('missing-asset', status: 409);
      }
      meta['phase'] = 'approved';
      (r['history']! as List<Object?>).add({'ts': now(), 'type': 'approve'});
      return stateOf(r);
    });
  }

  /// Takes the approval of the draft [id] back.
  Future<Json> unapprove(String id) => change(id, (r) {
    final meta = r['meta']! as Json;
    if (meta['phase'] == 'approved') meta['phase'] = 'editing';
    return stateOf(r);
  });

  /// The names of the stored pictures of the draft [id].
  Future<List<String>> assets(String id) async {
    final prefix = assetKey(id, '');
    return [
      for (final key in await store.list(prefix)) key.substring(prefix.length),
    ]..sort();
  }

  /// Puts [patch] into the record [r], carries the pending proposals along and
  /// adds a version of [kind] when anything changed.
  Json apply(Json r, Json patch, String kind) {
    final meta = r['meta']! as Json;
    if (patch['base'] case final int base when base != meta['version']) {
      throw SiteError('stale', status: 409, state: stateOf(r));
    }
    if (patch['phase'] == 'approved') {
      throw const SiteError('bad-phase', status: 409);
    }
    final old = r['text']! as String;
    final before = [old, meta['to'], meta['subject']];
    var differs = false;
    if (patch['text'] case final String text when text != old) {
      r['text'] = text;
      differs = true;
    }
    differs |= applyFields(meta, patch);
    final text = r['text']! as String;
    final touched = !sameJson(before, [text, meta['to'], meta['subject']]);
    if (touched && meta['phase'] == 'approved') meta['phase'] = 'editing';
    var prop = proposals.remap(r['prop']! as Json, old, text);
    if (patch.containsKey('revive')) {
      prop = proposals.revived(prop, patch['revive'], text);
    }
    if (patch.containsKey('drop')) {
      prop = proposals.dropped(prop, patch['drop']);
    }
    r['prop'] = prop;
    if (differs) {
      final version = (meta['version']! as int) + 1;
      meta['version'] = version;
      (r['history']! as List<Object?>).add({
        'v': version,
        'ts': now(),
        'type': kind,
        'text': text,
        for (final key in _versioned) key: meta[key],
      });
    }
    return stateOf(r);
  }
}

/// The meta of a new draft.
Json newMeta(String id, String kind, double ts) => {
  'id': id,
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
  'updated': ts,
};

/// A record around [meta]: no pending proposals, one `create` version of
/// [text].
Json newRecord(Json meta, double ts, {String text = ''}) => {
  'meta': meta,
  'text': text,
  'history': <Object?>[
    {'v': 0, 'ts': ts, 'type': 'create', 'text': text, 'claude': <Object?>[]},
  ],
  'prop': proposals.empty(),
};
