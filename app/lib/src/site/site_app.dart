/// The demo's page: the same app, with [SiteClient] as its server.
library;

import 'dart:async';
import 'dart:math';

import 'package:draft_studio_app/src/app.dart';
import 'package:draft_studio_app/src/browser.dart';
import 'package:draft_studio_app/src/site/chatbot_dialog.dart';
import 'package:draft_studio_app/src/site/site_browser.dart';
import 'package:draft_studio_app/src/site/site_claude.dart';
import 'package:draft_studio_app/src/site/site_client.dart';
import 'package:draft_studio_app/src/site/site_drafts.dart';
import 'package:draft_studio_app/src/site/site_sample.dart';
import 'package:draft_studio_app/src/site/site_store.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

/// Shows the printable page [html] called [title] to the browser's printer.
typedef PrintPage = Future<void> Function(String title, String html);

/// A new draft id: 12 hex digits.
String newDraftId() {
  final random = Random.secure();
  return [
    for (var i = 0; i < 6; i++)
      random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
}

/// The demo over the parts that only a browser has.
DraftStudioApp siteApp({
  required Browser browser,
  required SiteStore store,
  required http.Client files,
  required Digest digest,
  required PrintPage printPage,
}) {
  final page = SiteBrowser(browser);
  final navigator = GlobalKey<NavigatorState>();
  final drafts = SiteDrafts(
    store,
    now: () => DateTime.now().millisecondsSinceEpoch / 1000,
    changed: page.changed,
    sample: (ts) => sampleRecord(page.languages.firstOrNull ?? 'en', ts),
  );
  final client = SiteClient(
    drafts: drafts,
    claude: SiteClaude(
      drafts,
      (call, prompt) =>
          askChatbot(navigator.currentState!.overlay!.context, call, prompt),
    ),
    files: files,
    digest: digest,
    newId: newDraftId,
    build: page.build,
  );
  return DraftStudioApp(
    browser: page,
    client: client,
    navigatorKey: navigator,
    hasGmail: false,
    printPdf: (id) async {
      final (title, html) = await client.printable(id);
      await printPage(title, html);
    },
  );
}
