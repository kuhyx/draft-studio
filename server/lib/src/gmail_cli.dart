/// Gmail through the claude.ai Gmail connector in a headless `claude -p`.
///
/// The allowlist, not the prompt, enforces "never send": send/reply/forward are
/// also explicitly disallowed. delete_draft is allowed only to replace a stored
/// draft that has files (update_draft would drop them). The transcript is
/// checked afterwards and every mismatch throws: exactly one draft write,
/// carrying exactly the approved fields, on the stored id or as a new draft
/// whose id the connector returned; a replace deletes only the stored id, once,
/// after the new draft exists.
///
/// The subprocess env carries DRAFT_STUDIO_DRAFT_ID so kuhy's outbound hook
/// (`~/.claude/hooks/outbound_draft_gate.py`) can check the approval too when
/// it loads.
library;

import 'dart:convert';
import 'dart:io';

import 'package:draft_studio_server/src/claude.dart';
import 'package:draft_studio_server/src/env.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/mail.dart';
import 'package:draft_studio_server/src/storebase.dart';
import 'package:draft_studio_server/src/subprocess.dart';
import 'package:draft_studio_server/src/transcript.dart';
import 'package:path/path.dart' as p;

/// Built-ins --restricted keeps that no step needs, so none may run (a file
/// reference miss once sent the model off to Glob). Read stays: seen live, the
/// connector fills a file reference only when the session may Read the file
/// (cwd or --add-dir).
const deniedBuiltins = [
  'Bash',
  'Glob',
  'Grep',
  'Edit',
  'Write',
  'NotebookEdit',
  'Task',
  'Skill',
  'SendMessage',
  'CronDelete',
  'ScheduleWakeup',
  'PushNotification',
  'EnterWorktree',
  'ExitWorktree',
  'WebSearch',
  'WebFetch',
];

/// Linux caps one argv string at 128 KiB (MAX_ARG_STRLEN) and the prompt is
/// one.
const maxPromptBytes = 120000;

/// What the run has to answer.
const Json upsertSchema = {
  'type': 'object',
  'properties': {
    'id': {'type': 'string'},
    'created': {'type': 'boolean'},
  },
  'required': ['id', 'created'],
  'additionalProperties': false,
};

/// Empty working dir of the `claude -p` run, under the data dir (never /tmp:
/// tmpfs, wiped on reboot).
String sessionCwd() {
  final cwd = p.join(defaultDataDir(), 'gmail-cwd');
  Directory(cwd).createSync(recursive: true);
  return cwd;
}

/// The env of the `claude -p` run: ours plus the draft studio id the outbound
/// hook checks.
Map<String, String> subprocessEnv(String studioId) => {
  ...environment,
  'DRAFT_STUDIO_DRAFT_ID': studioId,
};

const _fields =
    'exactly the fields of the JSON below, copied unchanged '
    '(an attachment content is a file reference the app fills in)';
const _same = 'with $_fields';

String _prompt(Plan plan) {
  final gid = plan.gmailId;
  final String step;
  if (plan.replace) {
    step =
        'This mail has files and update_draft would drop them, so never call '
        'update_draft. Call create_draft once $_same. Then call delete_draft '
        'once with draftId "$gid" to remove the old version (if it is already '
        'gone, that is fine). Return the new draft id with created=true.';
  } else if (gid.isNotEmpty) {
    step =
        'First call get_draft with draftId "$gid". If it exists, call '
        'update_draft once with draftId "$gid" and $_fields, and return that '
        'id with created=false. If it does not exist, call create_draft once '
        '$_same and return the new draft id with created=true.';
  } else {
    step =
        'Call create_draft once $_same and return the new draft id with '
        'created=true.';
  }
  return 'Write a Gmail draft. Never send anything: only draft tools are '
      'allowed. $step\n\nFields (JSON):\n${encode(plan.mail.payload())}';
}

/// Gmail through the claude.ai Gmail connector in a headless `claude -p`.
final class CliGmail implements Gmail {
  /// Runs [binary] with [model], at most [timeout] per call.
  const new({
    required this.binary,
    this.model = 'sonnet',
    this.timeout = const Duration(seconds: 300),
    this.run = runProcess,
  });

  /// The `claude` command.
  final String binary;

  /// The model's name.
  final String model;

  /// How long one call may take.
  final Duration timeout;

  /// Runs the command.
  final Run run;

  @override
  Future<Json> upsert(Mail mail, String gmailId, String studioId) async {
    final plan = Plan(mail, gmailId);
    final prompt = _prompt(plan);
    if (utf8.encode(prompt).length > maxPromptBytes) {
      throw const GmailError('mail too long for one claude -p prompt');
    }
    final argv = [
      binary,
      '-p',
      prompt,
      '--model',
      model,
      '--restricted',
      ...permissionArgs,
      '--setting-sources',
      '',
      '--no-session-persistence',
      '--system-prompt',
      'You write Gmail drafts with the draft tools only. You never send mail.',
      '--allowedTools',
      plan.allowed.join(','),
      '--disallowedTools',
      [...plan.forbidden, ...deniedBuiltins].join(','),
      // --restricted confines file access to the cwd; the connector fills a
      // file reference only from a folder the session may read (seen live).
      for (final dir in plan.fileDirs) ...['--add-dir', dir],
      '--output-format',
      'json',
      '--json-schema',
      encode(upsertSchema),
    ];
    final stdout = await claudeOutput(
      () => run(
        argv,
        timeout: timeout,
        workingDirectory: sessionCwd(),
        env: subprocessEnv(studioId),
      ),
      GmailError.new,
    );
    final Json out;
    final List<Call> used;
    try {
      out = parseResult(stdout);
      used = calls(stdout);
    } on Exception catch (e) {
      throw GmailError('unreadable transcript: $e');
    }
    check(used, out, plan);
    return {'id': out['id'], 'created': out['created']};
  }
}
