import 'package:design_system/design_system.dart';
import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/editor_scope.dart';
import 'package:draft_studio_app/src/list_page.dart';
import 'package:draft_studio_app/src/studio.dart';
import 'package:material_ui/material_ui.dart';

/// The questions about the text, with Claude's answers: the newest on top.
class AskCards extends StatelessWidget {
  /// Shows it for [editor].
  const new(this.editor, {super.key});

  /// The open draft.
  final Editor editor;

  @override
  Widget build(BuildContext context) {
    final asks = editor.session.asks;
    if (asks.isEmpty) return const SizedBox.shrink();
    return Semantics(
      container: true,
      explicitChildNodes: true,
      identifier: 'asks',
      label: Studio.wordsOf(context).label('asks'),
      child: SelectionArea(
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacing.sm,
            children: [for (final ask in asks.reversed) _AskCard(ask)],
          ),
        ),
      ),
    );
  }
}

class _AskCard extends StatelessWidget {
  const new(this.ask);

  final Ask ask;

  /// What the owner and Claude wrote keeps its own direction inside an RTL
  /// page.
  Widget _words(String words, [TextStyle? style]) =>
      Text(words, textDirection: directionOf(words), style: style);

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final direction = directionOf(ask.span) ?? Directionality.of(context);
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacing.sm,
        children: [
          Directionality(
            textDirection: direction,
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: BorderDirectional(
                  start: BorderSide(color: colors.primary, width: 3),
                ),
              ),
              child: Padding(
                padding: const EdgeInsetsDirectional.only(start: AppSpacing.sm),
                child: _words(
                  ask.span,
                  TextStyle(color: colors.onSurfaceVariant),
                ),
              ),
            ),
          ),
          _words(ask.question, const TextStyle(fontWeight: FontWeight.w600)),
          _words(ask.answer),
        ],
      ),
    );
  }
}
