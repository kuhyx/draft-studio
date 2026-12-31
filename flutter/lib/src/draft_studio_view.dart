/// The widget that other apps show.
library;

import 'dart:async';

import 'package:draft_studio/src/draft_editor.dart';
import 'package:draft_studio/src/draft_link.dart';
import 'package:draft_studio/src/draft_session.dart';
import 'package:draft_studio/src/models.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Lets the owner write the draft [seed], ask Claude about it, approve it and
/// put it in Gmail. It fills its place, so give it the body of a page.
class DraftStudioView extends StatefulWidget {
  /// Creates the view.
  const new({required this.seed, required this.link, this.leading, super.key});

  /// Which draft to show. For another draft give the view another key.
  final DraftSeed seed;

  /// The way to the server.
  final DraftLink link;

  /// A control at the start of the tools, such as the way back.
  final Widget? leading;

  @override
  State<DraftStudioView> createState() => _DraftStudioViewState();
}

class _DraftStudioViewState extends State<DraftStudioView> {
  DraftSession? _session;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  Future<void> _open() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(
      () => _session = DraftSession(
        seed: widget.seed,
        prefs: prefs,
        phone: const PhoneWriter(),
      ),
    );
  }

  @override
  void dispose() {
    _session?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => switch (_session) {
    null => const SizedBox.shrink(),
    final session => DraftEditor(
      session: session,
      link: widget.link,
      leading: widget.leading,
    ),
  };
}
