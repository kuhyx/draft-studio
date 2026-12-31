/// The row of buttons above the text.
library;

import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:draft_studio/src/draft_parts.dart';
import 'package:draft_studio/src/draft_session.dart';
import 'package:draft_studio/src/models.dart';
import 'package:draft_studio/src/notice.dart';
import 'package:material_ui/material_ui.dart';

/// What is needed at each draft has a button; the rest is in the menu.
class EditorTools extends StatelessWidget {
  /// Creates the row.
  const new({
    required this.session,
    required this.onRefresh,
    required this.onDone,
    required this.more,
    this.leading,
    super.key,
  });

  /// The open draft.
  final DraftSession session;

  /// Stands first, before the status.
  final Widget? leading;

  /// Brings both sides together.
  final VoidCallback onRefresh;

  /// Tells the owner how a piece of work ended.
  final Future<void> Function(Future<DraftNotice?> work) onDone;

  /// The lines of the menu.
  final List<MenuLine> more;

  @override
  Widget build(BuildContext context) {
    final isApproved = session.isApproved;
    final jobs = session.jobs;
    return Row(
      children: [
        ?leading,
        StatusButton(status: session.status, onPressed: onRefresh),
        const Spacer(),
        if (session.phase == DraftPhase.written) ...[
          IconButton(
            tooltip: 'Undo',
            onPressed: session.canUndo ? session.undo : null,
            icon: const Icon(Icons.undo),
          ),
          IconButton(
            tooltip: 'Redo',
            onPressed: session.canRedo ? session.redo : null,
            icon: const Icon(Icons.redo),
          ),
          AppTip(
            word: isApproved ? 'Unapprove' : 'Approve',
            demo: AppDemo.done,
            child: IconButton(
              isSelected: isApproved,
              onPressed: jobs.contains(DraftJob.approve)
                  ? null
                  : () => unawaited(
                      onDone(session.setApproved(approved: !isApproved)),
                    ),
              icon: const Icon(Icons.check_circle_outline),
              selectedIcon: const Icon(Icons.check_circle),
            ),
          ),
          if (session.seed.isMail)
            AppTip(
              word: 'Gmail',
              demo: AppDemo.send,
              child: IconButton(
                onPressed: jobs.contains(DraftJob.gmail)
                    ? null
                    : () => unawaited(onDone(session.toGmail())),
                icon: const Icon(Icons.outgoing_mail),
              ),
            ),
        ],
        if (more.isNotEmpty)
          PopupMenuButton<VoidCallback>(
            tooltip: 'More',
            onSelected: (act) => act(),
            itemBuilder: (_) => [
              for (final MenuLine(:icon, :label, :onTap) in more)
                PopupMenuItem(
                  value: onTap,
                  child: Row(
                    spacing: AppSpacing.md,
                    children: [
                      Icon(icon),
                      Flexible(child: Text(label)),
                    ],
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

/// A line of the menu.
class MenuLine {
  /// Creates the line.
  const new(this.icon, this.label, this.onTap);

  /// Its picture.
  final IconData icon;

  /// Its words.
  final String label;

  /// What it does.
  final VoidCallback onTap;
}
