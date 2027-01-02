import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:draft_studio_app/src/browser.dart';
import 'package:draft_studio_app/src/editor_page.dart';
import 'package:draft_studio_app/src/list_page.dart';
import 'package:draft_studio_app/src/router.dart';
import 'package:draft_studio_app/src/studio.dart';
import 'package:draft_studio_app/src/tips.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

/// Letters come from this app's own fonts: no page may load one from outside.
ThemeData withOwnFonts(ThemeData theme) => theme.copyWith(
  textTheme: theme.textTheme.apply(
    fontFamily: 'Roboto',
    fontFamilyFallback: const ['Symbols', 'Emoji'],
  ),
);

/// Draws everything larger on a very wide screen: kuhy's 4K screen runs at
/// one device pixel per logical pixel.
class BigScreen extends StatelessWidget {
  /// Scales [child] to 150% from 2400 px of width and to 200% from 3200 px.
  const new({required this.child, super.key});

  /// The page.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final scale = switch (media.size.width) {
      >= 3200 => 2.0,
      >= 2400 => 1.5,
      _ => 1.0,
    };
    // The box stays in the tree at every width, so no state is lost when the
    // window grows.
    return FittedBox(
      child: SizedBox.fromSize(
        size: media.size / scale,
        child: MediaQuery(
          data: media.copyWith(
            size: media.size / scale,
            padding: media.padding / scale,
            viewPadding: media.viewPadding / scale,
            viewInsets: media.viewInsets / scale,
          ),
          child: child,
        ),
      ),
    );
  }
}

/// The whole page.
class DraftStudioApp extends StatefulWidget {
  /// Creates the page on [browser], with [client] to reach the server.
  const new({
    required this.browser,
    required this.client,
    this.navigatorKey,
    this.hasGmail = true,
    this.printPdf,
    super.key,
  });

  /// The browser.
  final Browser browser;

  /// Reaches the server.
  final http.Client client;

  /// Reaches the navigator from outside, as for a dialog over every screen.
  final GlobalKey<NavigatorState>? navigatorKey;

  /// Whether a mail can become a Gmail draft here.
  final bool hasGmail;

  /// Makes a draft's PDF where the server cannot; null: the server does.
  final Future<void> Function(String draftId)? printPdf;

  @override
  State<DraftStudioApp> createState() => _DraftStudioAppState();
}

class _DraftStudioAppState extends State<DraftStudioApp> {
  late final PlaceRouter _router = PlaceRouter(
    (context, draft) => switch (draft) {
      null => const ListPage(),
      final id => EditorPage(id: id, key: ValueKey(id)),
    },
    navigatorKey: widget.navigatorKey,
  );
  late final Studio _studio = Studio(
    browser: widget.browser,
    client: widget.client,
    go: _router.go,
    hasGmail: widget.hasGmail,
    printPdf: widget.printPdf,
  );

  late final StreamSubscription<void> _leaves;

  @override
  void initState() {
    super.initState();
    unawaited(_studio.words.load());
    _leaves = widget.browser.leaving.listen(_leave);
  }

  /// A tab out of sight gets no frames. Without this last one the web engine
  /// never hears that its text field lost the focus, does not connect it
  /// again when the tab is back, and drops what is typed there.
  void _leave(void _) {
    if (widget.browser.hidden) WidgetsBinding.instance.scheduleWarmUpFrame();
  }

  @override
  void dispose() {
    unawaited(_leaves.cancel());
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
        child: Directionality(
          textDirection: words.direction,
          child: BigScreen(
            child: TipLayer(child: ClearFocus(child: child!)),
          ),
        ),
      ),
    ),
  );
}
