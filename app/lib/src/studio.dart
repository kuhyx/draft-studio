import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/browser.dart';
import 'package:draft_studio_app/src/build_watch.dart';
import 'package:draft_studio_app/src/desk.dart';
import 'package:draft_studio_app/src/live.dart';
import 'package:draft_studio_app/src/words.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

/// Everything the screens share, made once per page.
class Studio {
  /// Connects the parts to [browser] and the server behind [client].
  new({
    required this.browser,
    required http.Client client,
    required this.go,
    this.hasGmail = true,
    this.printPdf,
  }) : api = DraftApi(client, base: browser.origin),
       words = WordsKeeper(client, browser),
       live = LiveFeed(browser),
       watch = BuildWatch(client, browser);

  /// The browser.
  final Browser browser;

  /// The server.
  final DraftApi api;

  /// The interface language.
  final WordsKeeper words;

  /// Which drafts change.
  final LiveFeed live;

  /// Reloads on a new build.
  final BuildWatch watch;

  /// Opens a draft by id, or the list for null.
  final void Function(String? id) go;

  /// Whether a mail can become a Gmail draft here.
  final bool hasGmail;

  /// Makes the PDF of a draft in its own way, where the server has none.
  /// Null: the PDF comes from the server.
  final Future<void> Function(String draftId)? printPdf;

  /// Opens the draft [id].
  Future<Desk> open(String id) =>
      Desk.open(id: id, browser: browser, api: api, live: live, watch: watch);

  /// The parts above this [context].
  static Studio of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<StudioScope>()!.studio;

  /// The words above this [context]; it rebuilds when the language changes.
  static Words wordsOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<StudioScope>()!.words;

  /// Stops everything.
  Future<void> close() async {
    watch.close();
    words.dispose();
    await live.close();
  }
}

/// Hands the [Studio] and its current words down the tree.
class StudioScope extends InheritedWidget {
  /// Creates the scope.
  const new({
    required this.studio,
    required this.words,
    required super.child,
    super.key,
  });

  /// The shared parts.
  final Studio studio;

  /// The words now shown.
  final Words words;

  @override
  bool updateShouldNotify(StudioScope oldWidget) =>
      words != oldWidget.words || studio != oldWidget.studio;
}
