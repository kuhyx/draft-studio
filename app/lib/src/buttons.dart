import 'package:design_system/design_system.dart';
import 'package:draft_studio/drawings.dart';
import 'package:draft_studio_app/src/studio.dart';
import 'package:draft_studio_app/src/tips.dart';
import 'package:material_ui/material_ui.dart';

/// Which of the shared buttons a [LineButton] is.
enum LineButtonLook {
  /// `IconButton`: only the icon.
  plain,

  /// `FilledButton`: the main thing to do.
  primary,
}

/// An icon-only button. Its words come from the locale file: the label for a
/// screen reader, the tip for the bubble.
class LineButton extends StatelessWidget {
  /// Creates the button; with [onPressed] null it is off.
  const new({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.look = LineButtonLook.plain,
    this.tone,
    this.above = false,
    this.autofocus = false,
    this.pressed,
    this.busy = false,
    super.key,
  });

  /// Which icon, as in `iconPaths`.
  final String icon;

  /// The key of its words; also its semantics identifier.
  final String label;

  /// What it does.
  final VoidCallback? onPressed;

  /// Which button it is.
  final LineButtonLook look;

  /// What it means, when it is not a plain action.
  final AppButtonTone? tone;

  /// The bubble goes above, so the text below stays in view.
  final bool above;

  /// Takes the keyboard focus when it appears.
  final bool autofocus;

  /// For a button that stays down: whether it is. Null for any other.
  final bool? pressed;

  /// Its work is under way: a small bar is in the icon's place.
  final bool busy;

  Widget _button() {
    // The bar's own role would replace the button's, and its id on the web.
    final face = busy
        ? const ExcludeSemantics(child: AppProgress.small())
        : LineIcon(icon);
    if (look == LineButtonLook.primary) {
      return FilledButton(
        autofocus: autofocus,
        onPressed: onPressed,
        child: face,
      );
    }
    final meaning = tone;
    return (pressed ?? false)
        ? IconButton.filled(
            autofocus: autofocus,
            style: meaning == null ? null : AppButton.filled(meaning),
            onPressed: onPressed,
            icon: face,
          )
        : IconButton(
            autofocus: autofocus,
            style: meaning == null ? null : AppButton.tinted(meaning),
            onPressed: onPressed,
            icon: face,
          );
  }

  @override
  Widget build(BuildContext context) => Tip(
    label: label,
    above: above,
    // One node: the button's own, under the words of the locale file.
    child: MergeSemantics(
      child: Semantics(
        toggled: pressed,
        identifier: label,
        label: Studio.wordsOf(context).label(label),
        child: _button(),
      ),
    ),
  );
}
