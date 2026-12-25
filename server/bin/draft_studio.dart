/// The server, and the two jobs it starts itself as units of their own.
library;

import 'dart:io';

import 'package:draft_studio_server/src/boot.dart' as boot;
import 'package:draft_studio_server/src/callrun.dart' as callrun;
import 'package:draft_studio_server/src/capture/login.dart' as login;

Future<void> main(List<String> argv) async {
  switch (argv) {
    case ['callrun', final dir]:
      exitCode = await callrun.main([dir]);
    case ['capture', 'login', final origin]:
      exitCode = await login.main([origin]);
    default:
      await boot.run(argv);
  }
  // Timers of work that was cut off must not keep a stopped server alive.
  exit(exitCode);
}
