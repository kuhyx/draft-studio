/// The public demo: the same page without a server.
library;

import 'package:draft_studio_app/src/browser_web.dart';
import 'package:draft_studio_app/src/site/site_app.dart';
import 'package:draft_studio_app/src/site/site_store_web.dart';
import 'package:draft_studio_app/src/site/site_web.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:http/http.dart' as http;

/// Starts the demo.
void main() {
  usePathUrlStrategy();
  WidgetsFlutterBinding.ensureInitialized();
  SemanticsBinding.instance.ensureSemantics();
  runApp(
    siteApp(
      browser: WebBrowser(),
      store: IndexedDbStore(),
      files: http.Client(),
      digest: sha256Hex,
      printPage: printPage,
    ),
  );
}
