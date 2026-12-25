import 'package:design_system/design_system.dart';
import 'package:draft_studio_app/src/icons.dart';
import 'package:draft_studio_app/src/studio.dart';
import 'package:draft_studio_app/src/tips.dart';
import 'package:material_ui/material_ui.dart';

/// Addresses and requests are read letter by letter.
const TextStyle heldMono = TextStyle(
  fontFamily: 'monospace',
  fontFamilyFallback: ['Courier New', 'Courier'],
  fontSize: AppTextSize.label,
  height: 1.35,
);

/// The icon and the word of why something was stopped.
(String, String) reasonOf(String reason) => switch (reason) {
  'deny-list' => ('ban', 'reasonDenyList'),
  'submit' => ('post', 'reasonSubmit'),
  'input' => ('keys', 'reasonInput'),
  'form-submit' => ('form', 'reasonForm'),
  _ => ('swap', 'reasonRequest'),
};

final RegExp _strong = RegExp(r'[A-Za-z\u00C0-\u024F\u0590-\u08FF]');

/// The way [text] reads: that of its first letter, as `dir="auto"` does.
TextDirection directionOf(String text) {
  final first = _strong.firstMatch(text)?[0];
  return first != null && first.codeUnitAt(0) >= 0x590
      ? TextDirection.rtl
      : TextDirection.ltr;
}

/// An icon that names something and does nothing.
class HeldGlyph extends StatelessWidget {
  /// Shows [icon] with the words of [label].
  const new(this.icon, this.label, {this.color, super.key});

  /// Which icon.
  final String icon;

  /// The key of its words.
  final String label;

  /// Its colour.
  final Color? color;

  @override
  Widget build(BuildContext context) => Tip(
    label: label,
    child: Semantics(
      container: true,
      image: true,
      identifier: label,
      label: Studio.wordsOf(context).label(label),
      child: SizedBox.square(
        dimension: 32,
        child: Center(child: LineIcon(icon, size: 20, color: color)),
      ),
    ),
  );
}

/// An address or a reason, word for word. A screen reader reads each line by
/// itself, not all of a card's lines as one.
class HeldLine extends StatelessWidget {
  /// Shows [text].
  const new(this.text, {super.key});

  /// What the server sent.
  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    child: Text(text, style: heldMono, textDirection: TextDirection.ltr),
  );
}

/// The line of a request: `POST https://...` with the method in bold, any
/// other detail as it is. Long ones are cut until a press opens them whole.
class HeldDetail extends StatelessWidget {
  /// Shows [text]; [isOpen] shows all of it, [onPressed] flips that.
  const new(
    this.text, {
    required this.isOpen,
    required this.onPressed,
    this.methodColor,
    super.key,
  });

  /// What the server sent, word for word.
  final String text;

  /// Whether nothing is cut.
  final bool isOpen;

  /// Opens or cuts it.
  final VoidCallback onPressed;

  /// The colour of the method.
  final Color? methodColor;

  static final RegExp _request = RegExp(r'^([A-Z]+)( \S[\s\S]*)$');
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final parts = _request.firstMatch(text);
    final narrow = MediaQuery.sizeOf(context).width <= 760;
    return AppTap(
      onTap: onPressed,
      child: Container(
        width: double.infinity,
        constraints: const BoxConstraints(minHeight: AppButtonSize.touch),
        padding: const EdgeInsets.symmetric(horizontal: AppButtonSize.side),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          heightFactor: 1,
          child: Text.rich(
            TextSpan(
              children: [
                if (parts != null)
                  TextSpan(
                    text: parts[1],
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: methodColor ?? context.statusColors.warning,
                    ),
                  ),
                TextSpan(text: parts == null ? text : parts[2]),
              ],
            ),
            style: heldMono.copyWith(color: colors.onSurface),
            textDirection: directionOf(text),
            maxLines: isOpen ? null : (narrow ? 2 : 3),
            overflow: isOpen ? null : TextOverflow.ellipsis,
          ),
        ),
      ),
    );
  }
}
