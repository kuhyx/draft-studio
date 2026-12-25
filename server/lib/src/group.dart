/// A program with helpers of its own (chromium), ended as one group.
library;

import 'dart:io';

/// Starts [argv] as the leader of a new process group.
///
/// Killing only chromium itself leaves its helpers behind; [killGroup] reaches
/// all of them. [env] is the whole environment, not an addition.
Future<Process> startGroup(List<String> argv, {Map<String, String>? env}) =>
    Process.start(
      'setsid',
      argv,
      environment: env,
      includeParentEnvironment: env == null,
    );

/// Kills [leader] and everything it started; false when nothing was left.
bool killGroup(Process leader) =>
    Process.killPid(-leader.pid, ProcessSignal.sigkill);
