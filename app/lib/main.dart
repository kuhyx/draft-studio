import 'package:draft_studio_app/src/app.dart';
import 'package:draft_studio_app/src/browser_web.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:http/http.dart' as http;

/// Starts the page.
void main() {
  usePathUrlStrategy();
  // The page shows icons only: its words exist for screen readers and for the
  // tests that find things by them, so they are always there.
  WidgetsFlutterBinding.ensureInitialized();
  SemanticsBinding.instance.ensureSemantics();
  runApp(DraftStudioApp(browser: WebBrowser(), client: http.Client()));
}
