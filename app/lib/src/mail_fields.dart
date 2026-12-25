import 'package:design_system/design_system.dart';
import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/editor_field.dart';
import 'package:draft_studio_app/src/editor_scope.dart';
import 'package:material_ui/material_ui.dart';

/// The recipient and the subject of a mail.
class MailFields extends StatelessWidget {
  /// Shows it for [editor].
  const new(this.editor, {super.key});

  /// The open draft.
  final Editor editor;

  @override
  Widget build(BuildContext context) {
    final session = editor.session;
    final narrow = MediaQuery.sizeOf(context).width <= 760;
    final to = EditorField(
      icon: 'to',
      label: 'to',
      value: session.to,
      byClaude: session.toAuthor == 'claude',
      keyboard: TextInputType.emailAddress,
      onChanged: session.setTo,
    );
    final subject = EditorField(
      icon: 'subject',
      label: 'subject',
      value: session.subject,
      byClaude: session.subjectAuthor == 'claude',
      onChanged: session.setSubject,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm,
          ),
          child: Flex(
            direction: narrow ? Axis.vertical : Axis.horizontal,
            mainAxisSize: MainAxisSize.min,
            spacing: AppSpacing.md,
            children: narrow
                ? [to, subject]
                : [Expanded(child: to), Expanded(flex: 2, child: subject)],
          ),
        ),
        const Divider(height: 1),
      ],
    );
  }
}
