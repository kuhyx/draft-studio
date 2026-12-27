/// Approval: kuhy marks the draft he reviewed as fit to send.
///
/// Contract with kuhy's outbound-message hook
/// (`~/.claude/hooks/outbound_draft_gate.py`, `approval_problem()`): a draft is
/// approved while meta.json has `"phase": "approved"` and `approvedSha256`
/// equals the sha256 of draft.md's bytes on disk. The hash is taken from the
/// file, never from a string in memory, so any later write to draft.md breaks
/// the match even if this code is bypassed. `Store.save` drops the approval
/// when text, To or Subject change.
///
/// Approval is an event, not a text version: the version counter stays put, so
/// the editor's undo walk through saved versions never lands on it.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:draft_studio_server/src/clock.dart';
import 'package:draft_studio_server/src/errors.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/links.dart';
import 'package:draft_studio_server/src/store.dart';
import 'package:path/path.dart' as p;

/// A refused approval.
class ApprovalError extends ValueError {
  /// Refuses with the API error [code].
  const new(this.code) : super(code);

  /// The API error code.
  final String code;
}

/// A linked image that is not stored would leave as a broken picture: refused.
void _refuseMissingAssets(Store store, String draftId, String text) {
  final stored = {
    for (final item in store.listAssets(draftId)) item['name']! as String,
  };
  if (missingAssets(text, stored).isNotEmpty) {
    throw const ApprovalError('missing-asset');
  }
}

/// Approves the draft as it is on disk, if that is the text kuhy saw ([seen]).
///
/// Refuses "stale" when the saved text differs from what the editor showed,
/// "bad-phase" before the first draft exists, and "missing-asset" while the
/// text links an image the draft does not hold.
Json approve(Store store, String draftId, String seen) {
  final path = store.dir(draftId);
  final meta = store.meta(draftId);
  if (meta['phase'] != editing && meta['phase'] != approved) {
    throw const ApprovalError('bad-phase');
  }
  final draft = p.join(path, 'draft.md');
  if (readText(draft) != seen) throw const ApprovalError('stale');
  _refuseMissingAssets(store, draftId, seen);
  final hash = fileSha256(draft);
  meta['phase'] = approved;
  meta['approvedSha256'] = hash;
  // He read it: it is his now.
  meta.remove('by');
  store
    ..putMeta(draftId, meta)
    ..append(path, {'ts': now(), 'type': 'approve', 'sha256': hash});
  return store.get(draftId);
}

/// Takes the approval back; a draft that is not approved is left as it is.
Json unapprove(Store store, String draftId) {
  final path = store.dir(draftId);
  final meta = store.meta(draftId);
  if (meta['phase'] == approved) {
    meta
      ..['phase'] = editing
      ..remove('approvedSha256');
    store
      ..putMeta(draftId, meta)
      ..append(path, {'ts': now(), 'type': 'unapprove'});
  }
  return store.get(draftId);
}

/// (meta, text) of a draft kuhy approved: the one check before anything leaves.
///
/// Reads draft.md once and returns the very bytes it hashed, so text saved
/// between check and send can never ride along. Refuses "not-approved" unless
/// the phase is approved, "stale" when draft.md no longer matches
/// approvedSha256 (a write that bypassed the store), and "missing-asset" for
/// drafts approved before [approve] checked images.
(Json, String) approvedMail(Store store, String draftId) {
  final path = store.dir(draftId);
  final meta = store.meta(draftId);
  final data = File(p.join(path, 'draft.md')).readAsBytesSync();
  if (meta['phase'] != approved) throw const ApprovalError('not-approved');
  if (meta['approvedSha256'] != '${sha256.convert(data)}') {
    throw const ApprovalError('stale');
  }
  final text = utf8.decode(data);
  _refuseMissingAssets(store, draftId, text);
  return (meta, text);
}
