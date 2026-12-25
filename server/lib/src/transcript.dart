/// What a headless `claude -p` Gmail run did, read from its JSON transcript,
/// and the checks on it.
///
/// Every mismatch throws [GmailError]: exactly one draft write, carrying
/// exactly the approved fields, whose own result holds the claimed id (the
/// connector refuses in a plain result, without is_error); an update only on
/// the stored id; a replace (stored draft with files) creates first, then
/// deletes only the stored id, once.
library;

import 'dart:convert';

import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/mail.dart';
import 'package:path/path.dart' as p;

const _prefix = 'mcp__claude_ai_Gmail__';

/// The connector's tool names.
const createDraft = '${_prefix}create_draft';

/// Reads one draft.
const getDraft = '${_prefix}get_draft';

/// Writes over one draft.
const updateDraft = '${_prefix}update_draft';

/// Lists the drafts.
const listDrafts = '${_prefix}list_drafts';

/// Removes one draft.
const deleteDraft = '${_prefix}delete_draft';

/// What writing or updating a draft may use.
const List<String> allowedTools = [
  createDraft,
  getDraft,
  updateDraft,
  listDrafts,
];

/// What replacing a draft may use.
const List<String> replaceTools = [
  createDraft,
  getDraft,
  listDrafts,
  deleteDraft,
];

/// The tools that send mail.
const List<String> sendTools = [
  '${_prefix}send_message',
  '${_prefix}reply',
  '${_prefix}forward',
];

/// Never used by a write or an update.
const List<String> forbiddenTools = [...sendTools, deleteDraft];

/// StructuredOutput is how --json-schema returns the answer; it touches no
/// mail.
const List<String> safeBuiltins = ['ToolSearch', 'StructuredOutput'];

/// One tool call of the run; a null `result` means no tool_result came back.
typedef Call = ({String name, Json input, String? result, bool error});

String _text(Object? content) => switch (content) {
  final String text => text,
  final List<Object?> blocks => [
    for (final block in blocks)
      if (block is Json) block['text'] as String? ?? '',
  ].join(),
  _ => '',
};

/// The tool calls in order, each with its result; a [FormatException] for a
/// transcript of another shape.
List<Call> calls(String stdout) {
  final messages = jsonDecode(stdout);
  if (messages is! List) throw const FormatException('not a message list');
  final uses = <Json>[];
  final results = <Object?, (String, bool)>{};
  for (final message in messages) {
    if (message case {'message': {'content': final List<Object?> content}}) {
      for (final block in content) {
        if (block is! Json) throw const FormatException('block is no object');
        if (block['type'] == 'tool_use') {
          uses.add(block);
        } else if (block['type'] == 'tool_result') {
          results[block['tool_use_id']] = (
            _text(block['content']),
            block['is_error'] == true,
          );
        }
      }
    }
  }
  return [
    for (final use in uses)
      (
        name: switch (use['name']) {
          final String name => name,
          _ => throw const FormatException('tool use without a name'),
        },
        input: switch (use['input']) {
          null => <String, Object?>{},
          final Json input => input,
          _ => throw const FormatException('tool input is no object'),
        },
        result: results[use['id']]?.$1,
        error: results[use['id']]?.$2 ?? false,
      ),
  ];
}

bool _same(Object? a, Object? b) => switch ((a, b)) {
  (final Map<Object?, Object?> a, final Map<Object?, Object?> b) =>
    a.length == b.length &&
        a.keys.every((k) => b.containsKey(k) && _same(a[k], b[k])),
  (final List<Object?> a, final List<Object?> b) =>
    a.length == b.length && a.indexed.every((e) => _same(e.$2, b[e.$1])),
  _ => a == b,
};

bool _empty(Object? value) => switch (value) {
  null || '' || false || 0 => true,
  final List<Object?> list => list.isEmpty,
  _ => false,
};

bool _sameFields(Call call, Json payload) => _same({
  for (final MapEntry(:key, :value) in call.input.entries)
    if (!(call.name == updateDraft && key == 'draftId') && !_empty(value))
      key: value,
}, payload);

/// One upsert: the mail, the stored Gmail id, and the tools that flow may use.
final class Plan {
  /// Writes [mail] over the stored draft [gmailId] ('' for none).
  const new(this.mail, this.gmailId);

  /// The mail to write.
  final Mail mail;

  /// The stored Gmail draft id.
  final String gmailId;

  /// A stored draft with files is replaced (create, then delete), never
  /// updated.
  bool get replace => mail.attachments.isNotEmpty && gmailId.isNotEmpty;

  /// Folders of the files the attachments reference
  /// (`sha256:<hex>:<path>`).
  List<String> get fileDirs => {
    for (final attachment in mail.attachments)
      p.dirname(
        (attachment['content']! as String).split(':').skip(2).join(':'),
      ),
  }.toList()..sort();

  /// The connector tools this flow may use.
  List<String> get allowed => replace ? replaceTools : allowedTools;

  /// The connector tools this flow denies by name.
  List<String> get forbidden => replace ? sendTools : forbiddenTools;
}

/// Throws unless the transcript did exactly what the result [out] claims.
void check(List<Call> calls, Json out, Plan plan) {
  final gmailId = plan.gmailId;
  final bad = [
    for (final c in calls)
      if (!plan.allowed.contains(c.name) && !safeBuiltins.contains(c.name))
        c.name,
  ];
  if (bad.isNotEmpty) throw GmailError('unexpected tools used: $bad');
  final writes = [
    for (final (i, c) in calls.indexed)
      if (c.name == createDraft || c.name == updateDraft) i,
  ];
  if (writes.length != 1) {
    throw GmailError(
      writes.isEmpty ? 'no draft was written' : 'more than one draft write',
    );
  }
  final at = writes.single;
  final write = calls[at];
  if (!_sameFields(write, plan.mail.payload())) {
    throw const GmailError('draft fields differ from the approved mail');
  }
  final result = write.result;
  if (result == null || write.error) {
    throw const GmailError('the draft write failed');
  }
  final id = out['id'];
  final created = out['created'];
  if (id is! String || id.isEmpty || created is! bool) {
    throw GmailError('bad upsert result $out');
  }
  // The connector refuses in a plain result (no is_error), so the id must come
  // back in it.
  if (!result.contains(id)) {
    throw const GmailError('the draft write did not return the claimed id');
  }
  if (created && write.name != createDraft) {
    throw const GmailError('claimed a new draft without create_draft');
  }
  if (!created &&
      (write.name != updateDraft ||
          write.input['draftId'] != gmailId ||
          id != gmailId)) {
    throw const GmailError(
      'claimed an update without update_draft on the stored id',
    );
  }
  if (calls.any((c) => c.name == getDraft && c.input['draftId'] != gmailId)) {
    throw const GmailError('read a draft other than the stored one');
  }
  if (plan.replace) {
    final deletes = [
      for (final (i, c) in calls.indexed)
        if (c.name == deleteDraft) i,
    ];
    if (id == gmailId ||
        deletes.length != 1 ||
        deletes.single < at ||
        calls[deletes.single].input['draftId'] != gmailId) {
      throw const GmailError(
        'the stored draft was not replaced: new draft first, then delete the '
        'stored id once',
      );
    }
  } else if (gmailId.isNotEmpty &&
      write.name == createDraft &&
      !calls.take(at).any((c) => c.name == getDraft)) {
    throw const GmailError(
      'created a new draft without checking the stored one',
    );
  }
}
