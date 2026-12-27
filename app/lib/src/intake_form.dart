import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/buttons.dart';
import 'package:draft_studio_app/src/editor_scope.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

final _strong = RegExp(r'\p{L}', unicode: true);
final _rightToLeft = RegExp(r'[\u0590-\u08ff\ufb1d-\ufdff\ufe70-\ufefc]');

/// The way [text] reads, from its first letter, as `dir="auto"` does.
TextDirection directionOf(String text) {
  final first = _strong.firstMatch(text)?[0];
  return first != null && _rightToLeft.hasMatch(first)
      ? TextDirection.rtl
      : TextDirection.ltr;
}

/// Claude's questions before the first text.
class IntakeForm extends StatefulWidget {
  /// Shows it for [editor].
  const new(this.editor, {super.key});

  /// The open draft.
  final Editor editor;

  @override
  State<IntakeForm> createState() => _IntakeFormState();
}

class _IntakeFormState extends State<IntakeForm> {
  final _form = FocusNode(skipTraversal: true, canRequestFocus: false);
  final _first = FocusNode();
  List<String> _questions = const [];
  List<TextEditingController> _answers = const [];

  @override
  void initState() {
    super.initState();
    _take();
  }

  @override
  void didUpdateWidget(IntakeForm old) {
    super.didUpdateWidget(old);
    _take();
  }

  /// New questions get new, empty answers. The first one gets the focus, but
  /// never one taken from outside the form.
  void _take() {
    final open = [
      for (final question in widget.editor.session.intake)
        if (question.answer == null) question.text,
    ];
    if (listEquals(open, _questions)) return;
    final focus = _questions.isEmpty || _form.hasFocus;
    final old = _answers;
    _questions = open;
    _answers = [for (final _ in open) TextEditingController()];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final answer in old) {
        answer.dispose();
      }
      if (mounted && focus) _first.requestFocus();
    });
  }

  @override
  void dispose() {
    for (final answer in _answers) {
      answer.dispose();
    }
    _form.dispose();
    _first.dispose();
    super.dispose();
  }

  void _send() {
    final editor = widget.editor;
    final answers = [for (final answer in _answers) answer.text];
    unawaited(editor.run(() => editor.session.sendAnswers(answers)));
  }

  Widget _row(int i) => Column(
    key: ObjectKey(_answers[i]),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: AppSpacing.xs,
    children: [
      ExcludeSemantics(
        child: Text(_questions[i], textDirection: directionOf(_questions[i])),
      ),
      MergeSemantics(
        child: Semantics(
          identifier: 'answer-$i',
          label: _questions[i],
          child: ListenableBuilder(
            listenable: _answers[i],
            builder: (context, _) => TextField(
              controller: _answers[i],
              focusNode: i == 0 ? _first : null,
              textDirection: directionOf(_answers[i].text),
              minLines: 2,
              maxLines: null,
            ),
          ),
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _form,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 720),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          spacing: AppSpacing.md,
          children: [
            for (var i = 0; i < _questions.length; i++) _row(i),
            LineButton(
              icon: 'send',
              label: 'sendAnswers',
              look: LineButtonLook.primary,
              onPressed: _send,
            ),
          ],
        ),
      ),
    ),
  );
}
