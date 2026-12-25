import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Where the page is: a draft's id, or null for the list.
typedef Place = ({String? draft});

/// Reads `/` and `/d/?id=...`, and writes them back. Old links keep working.
class PlaceParser extends RouteInformationParser<Place> {
  /// Creates the parser.
  const new();

  /// The address of the draft [id].
  static Uri addressOf(String id) =>
      Uri(path: '/d/', queryParameters: {'id': id});

  @override
  Future<Place> parseRouteInformation(RouteInformation routeInformation) =>
      SynchronousFuture(switch (routeInformation.uri) {
        Uri(path: '/d/' || '/d', :final queryParameters) => (
          draft: queryParameters['id'] ?? '',
        ),
        _ => (draft: null),
      });

  @override
  RouteInformation restoreRouteInformation(Place configuration) =>
      RouteInformation(
        uri: switch (configuration.draft) {
          null => Uri(path: '/'),
          final id => addressOf(id),
        },
      );
}

/// Shows the list or one draft. The browser's back button goes between them.
class PlaceRouter extends RouterDelegate<Place> with ChangeNotifier {
  /// Creates the router; [show] builds the screen of a place.
  new(this.show, {this.navigatorKey});

  /// Builds the screen.
  final Widget Function(BuildContext context, String? draft) show;

  /// Reaches the navigator from outside the screens.
  final GlobalKey<NavigatorState>? navigatorKey;

  Place _place = (draft: null);

  @override
  Place get currentConfiguration => _place;

  @override
  Future<void> setNewRoutePath(Place configuration) {
    _place = configuration;
    return SynchronousFuture(null);
  }

  /// Opens the draft [id], or the list for null, as a new page in the
  /// browser's history.
  void go(String? id) {
    if (id == _place.draft) return;
    _place = (draft: id);
    notifyListeners();
  }

  /// The browser handles back itself; an app-level back goes to the list.
  @override
  Future<bool> popRoute() {
    if (_place.draft == null) return SynchronousFuture(false);
    go(null);
    return SynchronousFuture(true);
  }

  @override
  Widget build(BuildContext context) => Navigator(
    key: navigatorKey,
    pages: [
      _Still(
        key: ValueKey(_place),
        child: Builder(builder: (context) => show(context, _place.draft)),
      ),
    ],
    onDidRemovePage: (_) {},
  );
}

/// A page that appears at once, as a web page does.
class _Still extends Page<void> {
  const new({required this.child, super.key});

  final Widget child;

  @override
  Route<void> createRoute(BuildContext context) => PageRouteBuilder(
    settings: this,
    transitionDuration: Duration.zero,
    reverseTransitionDuration: Duration.zero,
    pageBuilder: (context, _, _) => child,
  );
}
