/// What the owner must do before the server can be reached.
library;

import 'package:design_system/design_system.dart';
import 'package:draft_studio/src/draft_link.dart';
import 'package:material_ui/material_ui.dart';

/// Says that a sign-in is missing, or that this build knows no way.
class LinkCard extends StatelessWidget {
  /// Creates the card for [state].
  const new({
    required this.state,
    required this.link,
    required this.onOpen,
    super.key,
  });

  /// Where the owner stands now; null before the first look.
  final LinkState? state;

  /// The way to the server.
  final DraftLink link;

  /// He is in.
  final VoidCallback onOpen;

  /// Whether [state] is one that the owner must hear of here.
  static bool isNeeded(LinkState? state) =>
      state == LinkState.signIn || state == LinkState.notConfigured;

  void _signIn(BuildContext context) {
    final navigator = Navigator.of(context);
    navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Draft Studio')),
          body: link.signInPage(
            onOpen: () {
              navigator.pop();
              onOpen();
            },
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AppCard(
    padding: EdgeInsets.zero,
    child: ListTile(
      leading: Icon(
        state == LinkState.signIn ? Icons.lock_outline : Icons.cloud_off,
        color: AppPillTone.warning.color,
      ),
      title: Text(state == LinkState.signIn ? 'Unsynced' : 'Local'),
      trailing: state == LinkState.signIn
          ? IconButton(
              tooltip: 'Login',
              onPressed: () => _signIn(context),
              icon: const Icon(Icons.login),
            )
          : null,
    ),
  );
}
