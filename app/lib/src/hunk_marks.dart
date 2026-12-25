import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/buttons.dart';
import 'package:draft_studio_app/src/editor_scope.dart';
import 'package:draft_studio_app/src/icons.dart';
import 'package:draft_studio_app/src/studio.dart';
import 'package:draft_studio_app/src/text_marks.dart';
import 'package:material_ui/material_ui.dart';

/// How the text of [editor] shows Claude's open changes: a dashed line under
/// the span of each proposal, the old words struck, the new ones beside them
/// with accept and reject, and one pair for all of them after the last.
TextMarks hunkMarks(BuildContext context, Editor editor) {
  final session = editor.session;
  final proposals = session.proposals;
  if (proposals.isEmpty) return const TextMarks();
  final accent = Theme.of(context).colorScheme.primary;
  final danger = context.statusColors.danger;
  final span = TextStyle(
    decoration: TextDecoration.underline,
    decorationStyle: TextDecorationStyle.dashed,
    decorationColor: accent.withValues(alpha: 0.6),
  );
  final struck = TextStyle(
    decoration: TextDecoration.lineThrough,
    decorationStyle: TextDecorationStyle.solid,
    decorationColor: danger,
    color: danger,
    backgroundColor: danger.withValues(alpha: 0.1),
  );
  // The proposals come by their place and do not overlap, so the grafts are
  // made in the order of the text.
  final tints = <TextTint>[];
  final grafts = <TextGraft>[];
  for (final proposal in proposals) {
    final Proposal(:id, :from, :to, :missing) = proposal;
    if (to > from) tints.add(TextTint((from, to), span));
    for (final (index, hunk) in session.hunksOf(proposal).indexed) {
      if (hunk.to > hunk.from) {
        tints.add(TextTint((hunk.from, hunk.to), struck));
      }
      grafts.add(
        TextGraft(
          hunk.to,
          _Hunk(
            editor,
            proposal,
            index,
            hunk.insert,
            key: ValueKey('hunk-$id-$index'),
          ),
        ),
      );
    }
    if (missing.isNotEmpty) {
      grafts.add(TextGraft(to, _Missing(key: ValueKey('missing-$id'))));
    }
  }
  grafts.add(
    TextGraft(proposals.last.to, _All(editor, key: const ValueKey('all'))),
  );
  return TextMarks(tints: tints, grafts: grafts);
}

/// The new words of one change, with its accept and reject.
class _Hunk extends StatelessWidget {
  const new(this.editor, this.proposal, this.index, this.insert, {super.key});

  final Editor editor;
  final Proposal proposal;
  final int index;
  final String insert;

  void _settle({required bool accept}) => unawaited(
    editor.run(() => editor.session.settle(proposal, {index}, accept: accept)),
  );

  @override
  Widget build(BuildContext context) {
    final success = context.statusColors.success;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      identifier: 'hunk-${proposal.id}-$index',
      child: Wrap(
        spacing: 2,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (insert.isNotEmpty)
            Text(
              insert,
              style: TextStyle(
                color: success,
                backgroundColor: success.withValues(alpha: 0.14),
              ),
            ),
          LineButton(
            icon: 'check',
            label: 'acceptHunk',
            look: LineButtonLook.small,
            onPressed: () => _settle(accept: true),
          ),
          LineButton(
            icon: 'x',
            label: 'rejectHunk',
            look: LineButtonLook.small,
            onPressed: () => _settle(accept: false),
          ),
        ],
      ),
    );
  }
}

/// A proposal lacks screenshots Claude asked for.
class _Missing extends StatelessWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    image: true,
    identifier: 'missingImage',
    label: Studio.wordsOf(context).label('missingImage'),
    child: Padding(
      padding: const EdgeInsetsDirectional.only(start: AppSpacing.xs),
      child: LineIcon('imageOff', color: context.statusColors.danger),
    ),
  );
}

/// Accept and reject for every open change.
class _All extends StatelessWidget {
  const new(this.editor, {super.key});

  final Editor editor;

  /// One by one: each one taken moves the places of the others.
  void _acceptAll() {
    final session = editor.session;
    while (session.proposals.isNotEmpty) {
      session.accept(session.proposals.first);
    }
  }

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 2,
    children: [
      LineButton(
        icon: 'checkAll',
        label: 'acceptAll',
        look: LineButtonLook.small,
        onPressed: _acceptAll,
      ),
      // One undo step, so it can be taken back (kuhy 2026-12-19).
      LineButton(
        icon: 'xAll',
        label: 'rejectAll',
        look: LineButtonLook.small,
        onPressed: editor.session.rejectAll,
      ),
    ],
  );
}
