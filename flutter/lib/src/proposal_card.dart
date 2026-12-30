/// One change that Claude proposes.
library;

import 'package:design_system/design_system.dart';
import 'package:draft_studio/src/draft_session.dart';
import 'package:draft_studio/src/edits.dart';
import 'package:draft_studio/src/models.dart';
import 'package:draft_studio/src/picture_refs.dart';
import 'package:draft_studio/src/picture_strip.dart';
import 'package:draft_studio/src/tip_demo.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phone_claude/phone_claude.dart' show AnsweredByLabel;

/// Shows [proposal] word by word. A tap on a changed word leaves it out.
class ProposalCard extends StatefulWidget {
  /// Creates the card.
  const new({
    required this.session,
    required this.proposal,
    required this.onChange,
    super.key,
  });

  /// The draft it belongs to.
  final DraftSession session;

  /// The change.
  final Proposal proposal;

  /// The owner wants other words there.
  final VoidCallback onChange;

  @override
  State<ProposalCard> createState() => _ProposalCardState();
}

class _ProposalCardState extends State<ProposalCard> {
  final Set<int> _leftOut = {};
  final List<TapGestureRecognizer> _taps = [];

  void _forgetTaps() {
    for (final tap in _taps) {
      tap.dispose();
    }
    _taps.clear();
  }

  @override
  void dispose() {
    _forgetTaps();
    super.dispose();
  }

  void _toggle(int index) => setState(() {
    if (!_leftOut.remove(index)) _leftOut.add(index);
  });

  List<TextSpan> _words(BuildContext context, List<Splice> hunks) {
    _forgetTaps();
    final text = widget.session.body.text;
    final faint = Theme.of(context).disabledColor;
    final out = <TextSpan>[];
    var at = widget.proposal.from;
    for (final (index, hunk) in hunks.indexed) {
      final isOut = _leftOut.contains(index);
      final tap = TapGestureRecognizer()..onTap = () => _toggle(index);
      _taps.add(tap);
      out
        ..add(TextSpan(text: text.substring(at, hunk.from)))
        ..add(
          TextSpan(
            text: text.substring(hunk.from, hunk.to),
            recognizer: tap,
            style: isOut
                ? null
                : const TextStyle(
                    color: AppPalette.danger,
                    decoration: TextDecoration.lineThrough,
                  ),
          ),
        )
        ..add(
          TextSpan(
            text: hunk.insert,
            recognizer: tap,
            style: isOut
                ? TextStyle(
                    color: faint,
                    decoration: TextDecoration.lineThrough,
                  )
                : const TextStyle(
                    color: AppPalette.success,
                    fontWeight: FontWeight.w600,
                  ),
          ),
        );
      at = hunk.to;
    }
    return out..add(TextSpan(text: text.substring(at, widget.proposal.to)));
  }

  @override
  Widget build(BuildContext context) {
    final ProposalCard(:session, :proposal, :onChange) = widget;
    final hunks = session.hunksOf(proposal);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(TextSpan(children: _words(context, hunks))),
          if (picturesIn(proposal.replacement).isNotEmpty)
            PictureStrip(session: session, text: proposal.replacement),
          if (proposal.by case final by?)
            AnsweredByLabel(by, languageCode: 'en'),
          if (proposal.missing.isNotEmpty)
            const Tooltip(
              message: 'Missing',
              child: Icon(Icons.image_not_supported_outlined),
            ),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              DemoTip(
                label: 'rejectHunk',
                word: 'Reject',
                child: IconButton(
                  onPressed: () => session.reject(proposal),
                  icon: const Icon(Icons.close),
                ),
              ),
              DemoTip(
                label: 'change',
                word: 'Change',
                child: IconButton(
                  onPressed: onChange,
                  icon: const Icon(Icons.auto_fix_high),
                ),
              ),
              DemoTip(
                label: 'acceptHunk',
                word: 'Accept',
                child: IconButton(
                  onPressed: _leftOut.length == hunks.length
                      ? null
                      : () => session.accept(proposal, leftOut: {..._leftOut}),
                  icon: const Icon(Icons.check),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
