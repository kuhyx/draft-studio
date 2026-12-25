/// The way from the app to Draft Studio's server.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:relay_http_flutter/relay_http_flutter.dart';

/// Whether the server can be reached.
enum LinkState {
  /// Calls go through.
  open,

  /// The owner must sign in first, or give his passphrase.
  signIn,

  /// The sign-in could not be checked.
  offline,

  /// This build does not know where to go.
  notConfigured,
}

/// A way to the server.
abstract interface class DraftLink {
  /// Where the owner stands now. Never throws.
  Future<LinkState> check();

  /// Carries the calls, once [check] answered [LinkState.open].
  http.Client get client;

  /// The page that lets the owner in; it calls [onOpen] when he is.
  Widget signInPage({required VoidCallback onOpen});
}

/// For an app on the same PC as the server.
class DirectLink implements DraftLink {
  /// Creates the link over [client].
  const new(this.client);

  @override
  final http.Client client;

  @override
  Future<LinkState> check() async => LinkState.open;

  @override
  Widget signInPage({required VoidCallback onOpen}) => const SizedBox.shrink();
}

/// For an app on the phone: sealed requests through the owner's database. One
/// link serves the whole app.
class RelayLink implements DraftLink {
  /// Creates the link; [open] builds the door at the first need.
  new(this._open);

  /// Goes to the server through the database of [config].
  factory to(RelayFirebaseConfig config) =>
      RelayLink(() => RelayDoor.open(config, base: root));

  /// Where the bridge on the PC listens: its `--root`.
  static const root = 'draftstudio/v1';

  final Future<RelayDoor> Function() _open;
  RelayDoor? _door;

  @override
  Future<LinkState> check() async {
    try {
      final door = _door ??= await _open();
      if (!door.isConfigured) return LinkState.notConfigured;
      if (!await door.auth.hasSession()) return LinkState.signIn;
      return await door.gate.unlock() ? LinkState.open : LinkState.signIn;
    } on Exception {
      return LinkState.offline;
    }
  }

  @override
  http.Client get client => _door!.client;

  @override
  Widget signInPage({required VoidCallback onOpen}) =>
      RelayGate(door: _door!, builder: (_, _) => _Opened(onOpen));
}

/// Tells once that the gate is open.
class _Opened extends StatefulWidget {
  const new(this.onOpen);

  final VoidCallback onOpen;

  @override
  State<_Opened> createState() => _OpenedState();
}

class _OpenedState extends State<_Opened> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.onOpen());
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
