/// What the owner must do before the server can be reached.
library;

import 'package:design_system/design_system.dart';
import 'package:draft_studio/src/draft_link.dart';
import 'package:material_ui/material_ui.dart';

/// Says that a sign-in is missing, or that this build knows no way.
class LinkBanner extends StatelessWidget {
  /// Creates the banner for [state].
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
  Widget build(BuildContext context) => state == LinkState.signIn
      ? AppBanner(
          'Sign in to save this on your PC and to ask Claude.',
          tone: AppPillTone.warning,
          icon: Icons.lock_outline,
          action: IconButton(
            tooltip: 'Sign in',
            onPressed: () => _signIn(context),
            icon: const Icon(Icons.login),
          ),
        )
      : const AppBanner(
          'This version of the app cannot reach your PC. '
          'Your text stays on this device.',
          tone: AppPillTone.warning,
          icon: Icons.cloud_off,
        );
}
