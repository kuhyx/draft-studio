import 'package:design_system/design_system.dart';
import 'package:draft_studio_app/src/icons.dart';
import 'package:draft_studio_app/src/studio.dart';
import 'package:draft_studio_app/src/tips.dart';
import 'package:material_ui/material_ui.dart';

/// How a [LineButton] looks.
enum LineButtonLook {
  /// Only the icon, in a 48 by 48 field.
  plain,

  /// The accent fill: the main thing to do.
  primary,

  /// A small framed button, for rows inside a card or a text.
  small,
}

/// An icon-only button. Its words come from the locale file: the label for a
/// screen reader, the tip for the bubble.
class LineButton extends StatefulWidget {
  /// Creates the button; with [onPressed] null it is off.
  const new({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.look = LineButtonLook.plain,
    this.color,
    this.above = false,
    this.autofocus = false,
    super.key,
  });

  /// Which icon, as in `iconPaths`.
  final String icon;

  /// The key of its words; also its semantics identifier.
  final String label;

  /// What it does.
  final VoidCallback? onPressed;

  /// How it looks.
  final LineButtonLook look;

  /// The icon's colour, if not the usual one.
  final Color? color;

  /// The bubble goes above, so the text below stays in view.
  final bool above;

  /// Takes the keyboard focus when it appears.
  final bool autofocus;

  @override
  State<LineButton> createState() => _LineButtonState();
}

class _LineButtonState extends State<LineButton> {
  bool _hovered = false;
  bool _focused = false;

  void _press() => widget.onPressed?.call();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final primary = widget.look == LineButtonLook.primary;
    final small = widget.look == LineButtonLook.small;
    final on = widget.onPressed != null;
    final back = switch (widget.look) {
      LineButtonLook.primary => colors.primary,
      LineButtonLook.small => colors.surfaceContainer,
      LineButtonLook.plain => colors.surfaceContainer.withValues(alpha: 0),
    };
    final color =
        widget.color ??
        switch (widget.look) {
          LineButtonLook.primary => colors.onPrimary,
          LineButtonLook.small => colors.onSurface,
          LineButtonLook.plain => colors.onSurfaceVariant,
        };
    final face = DecoratedBox(
      decoration: BoxDecoration(
        color: _hovered && on
            ? Color.alphaBlend(colors.onSurface.withValues(alpha: 0.08), back)
            : back,
        border: Border.all(
          color: small ? colors.outline : colors.outline.withValues(alpha: 0),
        ),
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: SizedBox(
        width: primary ? 70 : (small ? 46 : 48),
        height: small ? 32 : 48,
        child: Center(
          child: LineIcon(
            widget.icon,
            size: widget.look == LineButtonLook.plain ? 24 : 20,
            color: color,
          ),
        ),
      ),
    );
    return Tip(
      label: widget.label,
      above: widget.above,
      child: Semantics(
        container: true,
        button: true,
        enabled: on,
        identifier: widget.label,
        label: Studio.wordsOf(context).label(widget.label),
        onTap: on ? _press : null,
        child: FocusableActionDetector(
          enabled: on,
          autofocus: widget.autofocus,
          mouseCursor: on ? SystemMouseCursors.click : MouseCursor.defer,
          onShowHoverHighlight: (value) => setState(() => _hovered = value),
          onShowFocusHighlight: (value) => setState(() => _focused = value),
          actions: {
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) => _press(),
            ),
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTap: on ? _press : null,
            child: Opacity(
              opacity: on ? 1 : 0.5,
              child: DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  border: _focused
                      ? Border.all(
                          color: colors.primary,
                          width: 2,
                          strokeAlign: BorderSide.strokeAlignOutside,
                        )
                      : null,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: face,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
