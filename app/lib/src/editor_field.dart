import 'package:design_system/design_system.dart';
import 'package:draft_studio_app/src/icons.dart';
import 'package:draft_studio_app/src/studio.dart';
import 'package:material_ui/material_ui.dart';

/// A one-line field of the draft with an icon before it. It shows [value], also
/// when that changed elsewhere; its words come from the locale file.
class EditorField extends StatefulWidget {
  /// Creates the field.
  const new({
    required this.icon,
    required this.label,
    required this.value,
    required this.onChanged,
    this.trims = false,
    this.byClaude = false,
    this.keyboard,
    super.key,
  });

  /// Which icon, as in `iconPaths`.
  final String icon;

  /// The key of its words; also its semantics identifier.
  final String label;

  /// What the draft holds.
  final String value;

  /// Takes what was typed.
  final ValueChanged<String> onChanged;

  /// The draft holds it without the outer blanks.
  final bool trims;

  /// Claude wrote it: the tint of authorship.
  final bool byClaude;

  /// The keyboard a phone shows.
  final TextInputType? keyboard;

  @override
  State<EditorField> createState() => _EditorFieldState();
}

class _EditorFieldState extends State<EditorField> {
  late final _text = TextEditingController(text: widget.value);

  @override
  void didUpdateWidget(EditorField old) {
    super.didUpdateWidget(old);
    final here = widget.trims ? _text.text.trim() : _text.text;
    // Writing the same words again would move the cursor.
    if (here != widget.value) _text.text = widget.value;
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      spacing: AppSpacing.xs,
      children: [
        LineIcon(widget.icon, color: colors.onSurfaceVariant),
        Expanded(
          child: MergeSemantics(
            child: Semantics(
              identifier: widget.label,
              label: Studio.wordsOf(context).label(widget.label),
              child: TextField(
                controller: _text,
                onChanged: widget.onChanged,
                keyboardType: widget.keyboard,
                autocorrect: false,
                enableSuggestions: false,
                decoration: widget.byClaude
                    ? InputDecoration(
                        // one-look: the tint says Claude wrote this field.
                        filled: true,
                        // one-look: the same tint as Claude's words.
                        fillColor: Color.alphaBlend(
                          AppPalette.info.withValues(alpha: 0.09),
                          colors.surfaceContainer,
                        ),
                      )
                    : const InputDecoration(),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
