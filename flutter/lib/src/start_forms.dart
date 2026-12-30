/// What comes before the first text: the brief and Claude's questions.
library;

import 'package:design_system/design_system.dart';
import 'package:draft_studio/src/models.dart';
import 'package:material_ui/material_ui.dart';

/// Asks the owner what he needs.
class BriefForm extends StatefulWidget {
  /// Creates the form.
  const new({
    required this.brief,
    required this.isBusy,
    required this.onSend,
    super.key,
  });

  /// What he said before, if Claude did not get to it.
  final String brief;

  /// Whether Claude works on it.
  final bool isBusy;

  /// Takes what he needs.
  final ValueChanged<String> onSend;

  @override
  State<BriefForm> createState() => _BriefFormState();
}

class _BriefFormState extends State<BriefForm> {
  late final _words = TextEditingController(text: widget.brief);

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: AppSpacing.md,
    children: [
      TextField(
        controller: _words,
        minLines: 4,
        maxLines: null,
        keyboardType: TextInputType.multiline,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(labelText: 'Brief'),
      ),
      ListenableBuilder(
        listenable: _words,
        builder: (_, _) => _SendButton(
          onPressed: widget.isBusy || _words.text.trim().isEmpty
              ? null
              : () => widget.onSend(_words.text.trim()),
        ),
      ),
    ],
  );
}

/// Shows Claude's questions; the owner may leave some empty.
class IntakeForm extends StatefulWidget {
  /// Creates the form.
  const new({
    required this.questions,
    required this.isBusy,
    required this.onSend,
    super.key,
  });

  /// All rounds, oldest first.
  final List<Question> questions;

  /// Whether Claude works on the answers.
  final bool isBusy;

  /// Takes the answers to the open questions, in their order.
  final ValueChanged<List<String>> onSend;

  @override
  State<IntakeForm> createState() => _IntakeFormState();
}

class _IntakeFormState extends State<IntakeForm> {
  final Map<int, TextEditingController> _answers = {};

  /// By the question's place: each look for news brings new objects.
  TextEditingController _answer(int index) =>
      _answers[index] ??= TextEditingController();

  @override
  void dispose() {
    for (final answer in _answers.values) {
      answer.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacing.md,
      children: [
        for (final (index, question) in widget.questions.indexed) ...[
          Text(question.text, style: theme.titleSmall),
          if (question.answer case final answer?)
            Text(answer.isEmpty ? 'Unanswered' : answer)
          else
            TextField(
              key: ValueKey(index),
              controller: _answer(index),
              minLines: 1,
              maxLines: null,
              keyboardType: TextInputType.multiline,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(hintText: 'Answer'),
            ),
        ],
        _SendButton(
          onPressed: widget.isBusy
              ? null
              : () => widget.onSend([
                  for (final (index, question) in widget.questions.indexed)
                    if (question.answer == null) _answer(index).text.trim(),
                ]),
        ),
      ],
    );
  }
}

class _SendButton extends StatelessWidget {
  const new({required this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerRight,
    child: AppTip(
      word: 'Send',
      demo: AppDemo.send,
      child: IconButton.filled(
        onPressed: onPressed,
        icon: const Icon(Icons.send),
      ),
    ),
  );
}
