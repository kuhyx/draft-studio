/// Builds what the page tests in test/live/e2e serve, when it is stale: the
/// Flutter page and the compiled server. scripts/live.sh runs it first, so no
/// test waits for a build.
library;

import '../test/live/e2e/build.dart';

Future<void> main() async {
  await buildPage();
  await buildServer();
}
