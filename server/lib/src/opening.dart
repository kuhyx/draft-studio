/// `POST /api/open`: another app opens its own draft by a key of its choosing
/// (the `flutter/` package).
///
/// Body `{"key", "kind", "to"?, "subject"?, "lang"?, "brief"?, "text"?}`;
/// answer: the draft state.
///
/// The first open makes the draft from those fields and starts it in
/// `editing`: the app brought a finished text, so there is no brief to answer.
/// Every later open returns the draft as it is now and ignores the fields: what
/// kuhy wrote is never overwritten by a new app version. A draft in the trash
/// is not live, so opening its key makes a fresh one.
///
/// Body `{"id"}`: the draft itself, for one picked from the list; 404 when it
/// is in the trash.
///
/// Both answers carry `holds`: the ids of the answers that wait on kuhy
/// (heldapi.dart) or for their collection. The app asks for the held view only
/// then: that one waits while a capture runs.
library;

import 'package:draft_studio_server/src/apiutil.dart';
import 'package:draft_studio_server/src/held.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/store.dart';

/// `<app>/<draft>`, so two apps never meet on one key.
final RegExp key = RegExp(r'^[a-z0-9_.-]{1,60}/[A-Za-z0-9_.-]{1,60}$');

const _fields = ['to', 'subject', 'lang', 'brief', 'text'];

/// The id of the live draft opened under [wanted].
String? byKey(Store store, String wanted) {
  for (final meta in store.listDrafts()) {
    if (meta['key'] == wanted) return '${meta['id']}';
  }
  return null;
}

/// The draft that [body] names by id or key, with its `holds`.
Json openDraft(Store store, Object? body) {
  final state = switch (body) {
    {'id': final String id} => store.get(id),
    _ => _openKey(store, body),
  };
  final meta = state['meta']! as Json;
  return {
    ...state,
    'holds': [
      for (final rec in HeldStore(store).list(meta['id']! as String)) rec['id'],
    ],
  };
}

/// The draft of the body's `key`, made from the other fields when there is
/// none yet.
Json _openKey(Store store, Object? body) {
  final wanted = body is Json ? body['key'] : null;
  if (body is! Json || wanted is! String || !key.hasMatch(wanted)) {
    throw ApiError(400, 'bad-key');
  }
  final kind = body['kind'];
  if (kind is! String || !kinds.contains(kind)) {
    throw ApiError(400, 'bad-kind');
  }
  final fields = <String, Object?>{
    for (final name in _fields) name: body.containsKey(name) ? body[name] : '',
  };
  if (!fields.values.every((value) => value is String)) {
    throw ApiError(400, 'bad-open');
  }
  var draftId = byKey(store, wanted);
  if (draftId == null) {
    draftId = store.create(kind)['id']! as String;
    final size = (fields['text']! as String).length;
    // The app's words, not kuhy's: they carry Claude's tint until he edits.
    store
      ..save(draftId, {
        ...fields,
        'claude': [
          if (size > 0) [0, size],
        ],
        'toAuthor': 'claude',
        'phase': editing,
      })
      ..updateMeta(draftId, {'key': wanted});
  }
  return store.get(draftId);
}
