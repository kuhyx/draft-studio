/// `draft_studio callrun <call dir>`: one Claude call, in a process the server
/// does not own.
///
/// The server writes `call.json` (`{"method", "ctx", "capture"?, "error"?}`)
/// and starts this in its own systemd unit (`detach.dart`), so a server restart
/// does not touch it. The answer goes to `result.json` (`{"ok": true, "value"}`
/// or `{"ok": false, "error"}`), written atomically; `pid` tells the server the
/// call is alive (`durable.dart`). A call that fails still ends in a result:
/// only a killed process has none.
library;

import 'dart:io';

import 'package:draft_studio_server/src/atomic.dart';
import 'package:draft_studio_server/src/callio.dart';
import 'package:draft_studio_server/src/claude.dart';
import 'package:draft_studio_server/src/claude_fake.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/log.dart';
import 'package:path/path.dart' as p;

/// The start time (clock ticks since boot) of process [id]; null when there is
/// none.
int? procStart(int id) {
  final String stat;
  try {
    stat = File('/proc/$id/stat').readAsStringSync();
  } on FileSystemException {
    return null;
  }
  final fields = stat.substring(stat.lastIndexOf(')') + 1).trim().split(' ');
  return int.parse(fields[19]);
}

Future<Object?> _invoke(Claude claude, Json call) {
  final ctx = switch (call['method']) {
    'intake' ||
    'draft' ||
    'ask' ||
    'rewrite' ||
    'fix_capture' => ctxFromJson(call['ctx']! as Json),
    final other => throw ClaudeError('not a call: $other'),
  };
  return switch (call['method']) {
    'intake' => claude.intake(ctx),
    'draft' => claude.draft(ctx),
    'ask' => claude.ask(ctx),
    'rewrite' => claude.rewrite(ctx),
    _ => claude.fixCapture(
      ctx,
      call['capture']! as Json,
      call['error']! as Json,
    ),
  };
}

/// Runs the call in `args[0]`; always 0 once a result is written.
Future<int> main(
  List<String> args, {
  Claude Function() factory = makeClaude,
}) async {
  final cdir = args[0];
  writeText(p.join(cdir, 'pid'), '$pid ${procStart(pid)}');
  final call = readJson(p.join(cdir, 'call.json')) as Json? ?? {};
  Json result;
  try {
    result = {'ok': true, 'value': await _invoke(factory(), call)};
  } on ClaudeError catch (e) {
    result = {'ok': false, 'error': '$e'};
  } on Object catch (e, trace) {
    log.severe('call $cdir failed', e, trace);
    result = {'ok': false, 'error': '${e.runtimeType}: $e'};
  }
  writeJson(p.join(cdir, 'result.json'), result);
  return 0;
}
