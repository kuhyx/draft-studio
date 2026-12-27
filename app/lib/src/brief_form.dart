import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/buttons.dart';
import 'package:draft_studio_app/src/editor_scope.dart';
import 'package:draft_studio_app/src/studio.dart';
import 'package:material_ui/material_ui.dart';

/// Where the owner says what he needs.
class BriefForm extends StatefulWidget {
  /// Shows it for [editor].
  const new(this.editor, {super.key});

  /// The open draft.
  final Editor editor;

  @override
  State<BriefForm> createState() => _BriefFormState();
}

class _BriefFormState extends State<BriefForm> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _send() {
    final words = _text.text.trim();
    if (words.isEmpty) return;
    final editor = widget.editor;
    unawaited(editor.run(() => editor.session.sendBrief(words)));
  }

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 720),
    child: Padding(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        spacing: AppSpacing.md,
        children: [
          MergeSemantics(
            child: Semantics(
              identifier: 'brief',
              label: Studio.wordsOf(context).label('brief'),
              child: TextField(
                controller: _text,
                autofocus: true,
                minLines: 6,
                maxLines: null,
              ),
            ),
          ),
          LineButton(
            icon: 'send',
            label: 'sendBrief',
            look: LineButtonLook.primary,
            onPressed: _send,
          ),
        ],
      ),
    ),
  );
}
