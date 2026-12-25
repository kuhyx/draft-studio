import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:draft_studio_app/src/browser.dart';
import 'package:draft_studio_app/src/editor_page.dart';
import 'package:draft_studio_app/src/list_page.dart';
import 'package:draft_studio_app/src/router.dart';
import 'package:draft_studio_app/src/studio.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

/// Letters come from this app's own fonts: no page may load one from outside.
ThemeData withOwnFonts(ThemeData theme) => theme.copyWith(
  textTheme: theme.textTheme.apply(
    fontFamily: 'Roboto',
    fontFamilyFallback: const ['Symbols', 'Emoji'],
  ),
);

/// The whole page.
class DraftStudioApp extends StatefulWidget {
  /// Creates the page on [browser], with [client] to reach the server.
  const new({required this.browser, required this.client, super.key});

  /// The browser.
  final Browser browser;

  /// Reaches the server.
  final http.Client client;

  @override
  State<DraftStudioApp> createState() => _DraftStudioAppState();
}

class _DraftStudioAppState extends State<DraftStudioApp> {
  final PlaceRouter _router = PlaceRouter(
    (context, draft) => switch (draft) {
      null => const ListPage(),
      final id => EditorPage(id: id, key: ValueKey(id)),
    },
  );
  late final Studio _studio = Studio(
    browser: widget.browser,
    client: widget.client,
    go: _router.go,
  );

  @override
  void initState() {
    super.initState();
    unawaited(_studio.words.load());
  }

  @override
  void dispose() {
    unawaited(_studio.close());
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp.router(
    title: 'draft studio',
    debugShowCheckedModeBanner: false,
    theme: withOwnFonts(buildLightTheme()),
    darkTheme: withOwnFonts(buildDarkTheme()),
    routerDelegate: _router,
    routeInformationParser: const PlaceParser(),
    builder: (context, child) => ValueListenableBuilder(
      valueListenable: _studio.words,
      builder: (context, words, _) => StudioScope(
        studio: _studio,
        words: words,
        child: Directionality(textDirection: words.direction, child: child!),
      ),
    ),
  );
}
