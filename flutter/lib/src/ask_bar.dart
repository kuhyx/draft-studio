/// Where the owner writes to Claude.
library;

import 'package:design_system/design_system.dart';
import 'package:draft_studio/src/draft_session.dart';
import 'package:draft_studio/src/tip_demo.dart';
import 'package:material_ui/material_ui.dart';

/// Two icons; one tap turns them into a field for the words to Claude.
class AskBar extends StatelessWidget {
  /// Creates the bar.
  const new({
    required this.asking,
    required this.about,
    required this.words,
    required this.onOpen,
    required this.onSend,
    required this.onClose,
    super.key,
  });

  /// [DraftJob.ask] or [DraftJob.rewrite] while the field is open.
  final DraftJob? asking;

  /// The part of the text that it is about; null for all of it.
  final String? about;

  /// What the owner writes.
  final TextEditingController words;

  /// Opens the field.
  final ValueChanged<DraftJob> onOpen;

  /// Sends the words.
  final VoidCallback onSend;

  /// Closes the field.
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) => switch (asking) {
    null => Row(
      mainAxisAlignment: MainAxisAlignment.center,
      spacing: AppSpacing.md,
      children: [
        DemoTip(
          label: 'ask',
          word: 'Ask',
          child: IconButton.filledTonal(
            onPressed: () => onOpen(DraftJob.ask),
            icon: const Icon(Icons.question_answer_outlined),
          ),
        ),
        DemoTip(
          label: 'rewrite',
          word: 'Rewrite',
          child: IconButton.filledTonal(
            onPressed: () => onOpen(DraftJob.rewrite),
            icon: const Icon(Icons.auto_fix_high),
          ),
        ),
      ],
    ),
    final job => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: AppSpacing.xs,
      children: [
        Text(
          about ?? 'Everything',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: TextField(
                controller: words,
                autofocus: true,
                minLines: 1,
                maxLines: 4,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  hintText: job == DraftJob.ask ? 'Question' : 'Changes',
                ),
              ),
            ),
            IconButton(
              tooltip: 'Cancel',
              onPressed: onClose,
              icon: const Icon(Icons.close),
            ),
            IconButton(
              tooltip: 'Send',
              onPressed: onSend,
              icon: const Icon(Icons.send),
            ),
          ],
        ),
      ],
    ),
  };
}
