import 'package:draft_studio_app/src/buttons.dart';
import 'package:draft_studio_app/src/editor_scope.dart';
import 'package:draft_studio_app/src/held_state.dart';
import 'package:draft_studio_app/src/icons.dart';
import 'package:draft_studio_app/src/text_marks.dart';
import 'package:material_ui/material_ui.dart';

/// How the text of [editor] shows the places that held answers are about: a
/// dashed line in the card's colour and a spinner after it, or a crossed-out
/// picture where the screenshots failed.
TextMarks heldMarks(BuildContext context, Editor editor) {
  final desk = HeldDesk.of(editor);
  final tints = <TextTint>[];
  final grafts = <TextGraft>[];
  for (final answer in editor.session.held.list) {
    // Every card takes its colour in the list's order, with a place or not.
    final hue = desk.hue(context, answer.id);
    final span = desk.place(answer);
    if (span == null) continue;
    final lit = editor.litHeld.value == answer.id;
    tints.add(
      TextTint(
        span,
        TextStyle(
          backgroundColor: hue.withValues(alpha: lit ? 0.34 : 0.14),
          decoration: TextDecoration.underline,
          decorationStyle: TextDecorationStyle.dashed,
          decorationColor: hue,
          decorationThickness: lit ? 3 : 2,
        ),
      ),
    );
    grafts.add(
      TextGraft(
        span.$2,
        ExcludeSemantics(
          key: Key('held-mark-${answer.id}'),
          child: answer.failed.isEmpty
              ? Spinning(child: LineIcon('spinner', size: 14, color: hue))
              : LineIcon('imageOff', size: 14, color: hue),
        ),
      ),
    );
  }
  grafts.sort((a, b) => a.at.compareTo(b.at));
  return TextMarks(tints: tints, grafts: grafts);
}
