/// Runs a command to its end and hands back what it wrote.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:draft_studio_server/src/env.dart';

/// How a command is run: [runProcess], or a stand-in in tests.
typedef Run = Future<ProcessResult> Function(
  List<String> argv, {
  Duration? timeout,
  String? workingDirectory,
  Map<String, String>? env,
});

/// Runs [argv] and returns its exit code and text output.
///
/// It sees [env], or this process's own [environment]. One that takes longer
/// than [timeout] is killed and throws a [TimeoutException]; one that cannot
/// start throws a [ProcessException].
Future<ProcessResult> runProcess(
  List<String> argv, {
  Duration? timeout,
  String? workingDirectory,
  Map<String, String>? env,
}) async {
  final process = await Process.start(
    argv.first,
    argv.sublist(1),
    workingDirectory: workingDirectory,
    environment: env ?? environment,
    includeParentEnvironment: false,
  );
  // `claude -p` waits for input as long as this pipe is open.
  unawaited(process.stdin.close());
  final ended = (
    _text(process.stdout),
    _text(process.stderr),
    process.exitCode,
  ).wait;
  final (out, err, code) = timeout == null
      ? await ended
      : await ended.timeout(
          timeout,
          onTimeout: () {
            process.kill(ProcessSignal.sigkill);
            throw TimeoutException('${argv.first} did not end', timeout);
          },
        );
  return ProcessResult(process.pid, code, out, err);
}

Future<String> _text(Stream<List<int>> bytes) =>
    const Utf8Decoder(allowMalformed: true).bind(bytes).join();

/// The end of what [done] wrote to its error output, for an error message.
String errorTail(ProcessResult done, int length) {
  final text = '${done.stderr}'.trim();
  return text.length > length ? text.substring(text.length - length) : text;
}
