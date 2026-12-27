/// The small parts of the editor.
library;

import 'package:design_system/design_system.dart';
import 'package:draft_studio/src/draft_session.dart';
import 'package:draft_studio/src/models.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phone_claude/phone_claude.dart' show AnsweredByLabel;

/// The day and the time of [at], in short.
String momentOf(BuildContext context, DateTime at) {
  final words = MaterialLocalizations.of(context);
  final time = words.formatTimeOfDay(
    TimeOfDay.fromDateTime(at),
    alwaysUse24HourFormat: true,
  );
  return '${words.formatShortDate(at)}, $time';
}

/// Asks for a new [value]; null when the owner leaves it as it is.
Future<String?> askLine(
  BuildContext context, {
  required String title,
  required String value,
  required String hint,
}) => showDialog<String>(
  context: context,
  builder: (context) => _LineDialog(title: title, value: value, hint: hint),
);

class _LineDialog extends StatefulWidget {
  const new({required this.title, required this.value, required this.hint});

  final String title;
  final String value;
  final String hint;

  @override
  State<_LineDialog> createState() => _LineDialogState();
}

class _LineDialogState extends State<_LineDialog> {
  late final _text = TextEditingController(text: widget.value);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _done() => Navigator.of(context).pop(_text.text.trim());

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _text,
      autofocus: true,
      onSubmitted: (_) => _done(),
      decoration: InputDecoration(hintText: widget.hint),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _done, child: const Text('Save')),
    ],
  );
}

/// Says where the text is. A tap tries again.
class StatusButton extends StatelessWidget {
  /// Creates the button for [status].
  const new({required this.status, required this.onPressed, super.key});

  /// Where the text is.
  final DraftStatus status;

  /// Brings both sides together.
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final (icon, tip) = switch (status) {
      DraftStatus.local => (Icons.cloud_queue, 'Only on this device so far'),
      DraftStatus.saving => (Icons.cloud_upload_outlined, 'Saving'),
      DraftStatus.saved => (Icons.cloud_done_outlined, 'Saved on your PC'),
      DraftStatus.offline => (
        Icons.cloud_off,
        'Only on this device: your PC does not answer',
      ),
      DraftStatus.refused => (
        Icons.sync_problem,
        'Only on this device: Draft Studio refused it',
      ),
    };
    return IconButton(tooltip: tip, onPressed: onPressed, icon: Icon(icon));
  }
}

/// A field of one line whose words may also change elsewhere.
class LineField extends StatefulWidget {
  /// Creates the field.
  const new({
    required this.label,
    required this.value,
    required this.onChanged,
    this.keyboard,
    super.key,
  });

  /// What belongs in it.
  final String label;

  /// The words now.
  final String value;

  /// Hears of each edit.
  final ValueChanged<String> onChanged;

  /// The keyboard that fits the words.
  final TextInputType? keyboard;

  @override
  State<LineField> createState() => _LineFieldState();
}

class _LineFieldState extends State<LineField> {
  late final _text = TextEditingController(text: widget.value);

  @override
  void didUpdateWidget(LineField old) {
    super.didUpdateWidget(old);
    if (widget.value != _text.text) _text.text = widget.value;
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _text,
    onChanged: widget.onChanged,
    keyboardType: widget.keyboard,
    decoration: InputDecoration(labelText: widget.label),
  );
}

/// A question and what Claude said.
class AnswerCard extends StatelessWidget {
  /// Creates the card of [ask].
  const new(this.ask, {super.key});

  /// The pair to show.
  final Ask ask;

  @override
  Widget build(BuildContext context) {
    final Ask(:span, :question, :answer) = ask;
    final theme = Theme.of(context).textTheme;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AppSpacing.xs,
        children: [
          Text(question, style: theme.titleSmall),
          Text(
            span,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.bodySmall,
          ),
          SelectableText(answer),
          if (ask.by case final by?) AnsweredByLabel(by, languageCode: 'en'),
        ],
      ),
    );
  }
}
