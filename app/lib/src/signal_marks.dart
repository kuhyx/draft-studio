import 'package:design_system/design_system.dart';
import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/editor_scope.dart';
import 'package:draft_studio_app/src/graft_layout.dart';
import 'package:draft_studio_app/src/text_marks.dart';
import 'package:material_ui/material_ui.dart';

/// How the text of [editor] shows for a moment that an answer of Claude did
/// not land as it was sent: a tint on the place and a glyph after it.
/// [toField] tells where a place of the draft lies in the text field.
TextMarks signalMarks(
  BuildContext context,
  Editor editor,
  int Function(int) toField,
) {
  final colors = context.statusColors;
  return TextMarks(
    grafts: [
      for (final signal in editor.session.signals.value)
        TextGraft(
          signal.end,
          _Signal(
            signal,
            signal.kind == SignalKind.stripped ? colors.warning : colors.danger,
            toField,
            key: Key('signal-${signal.id}'),
          ),
        ),
    ],
  );
}

/// The glyph pops up, stays and fades; the tint and ring of its place hold and
/// then fade with it. With reduced motion both stand still, without the ring.
class _Signal extends StatelessWidget {
  const new(this.signal, this.color, this.toField, {super.key});

  final Signal signal;
  final Color color;
  final int Function(int) toField;

  static final Animatable<double> _opacity = TweenSequence([
    TweenSequenceItem(tween: Tween(begin: 0, end: 1), weight: 12),
    TweenSequenceItem(tween: ConstantTween(1), weight: 58),
    TweenSequenceItem(tween: Tween(begin: 1, end: 0), weight: 30),
  ]);

  static final Animatable<double> _scale = TweenSequence([
    TweenSequenceItem(tween: Tween(begin: 0.6, end: 1.2), weight: 12),
    TweenSequenceItem(tween: Tween(begin: 1.2, end: 1), weight: 12),
    TweenSequenceItem(tween: ConstantTween(1), weight: 76),
  ]);

  static final Animatable<double> _tint = TweenSequence([
    TweenSequenceItem(tween: ConstantTween(1), weight: 60),
    TweenSequenceItem(tween: Tween(begin: 1, end: 0), weight: 40),
  ]);

  @override
  Widget build(BuildContext context) {
    final layout = context.findAncestorRenderObjectOfType<RenderGraftLayout>()!;
    final (icon, name) = switch (signal.kind) {
      SignalKind.stripped => (Icons.image_not_supported_outlined, 'stripped'),
      SignalKind.failed => (Icons.error_outline, 'failed'),
      SignalKind.overlap || SignalKind.gone => (Icons.close, 'gone'),
    };
    final face = Padding(
      padding: const EdgeInsetsDirectional.only(start: AppSpacing.xs),
      child: Icon(
        icon,
        color:
            (signal.kind == SignalKind.stripped
                    ? AppTone.warning
                    : AppTone.danger)
                .iconColor(Theme.of(context).colorScheme),
        semanticLabel: name,
      ),
    );
    Widget marked(double strength, Widget child, {bool ring = true}) =>
        CustomPaint(
          painter: _Place(
            context,
            layout,
            // Grafts at its end, the glyph among them, are not of the place.
            signal.end > signal.start
                ? TextSelection(
                    baseOffset: toField(signal.start),
                    extentOffset: toField(signal.end - 1) + 1,
                  )
                : null,
            color,
            strength,
            ring: ring,
          ),
          child: child,
        );
    return ExcludeSemantics(
      child: MediaQuery.disableAnimationsOf(context)
          ? marked(1, face, ring: false)
          : TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: signal.kind == SignalKind.failed
                  ? Signals.failedShown
                  : Signals.shown,
              builder: (_, at, child) => marked(
                _tint.transform(at),
                Opacity(
                  opacity: _opacity.transform(at),
                  child: Transform.scale(
                    scale: _scale.transform(at),
                    child: child,
                  ),
                ),
              ),
              child: face,
            ),
    );
  }
}

/// Paints the marked stretch of the text, which lies outside the glyph.
class _Place extends CustomPainter {
  const new(
    this.context,
    this.layout,
    this.span,
    this.color,
    this.strength, {
    required this.ring,
  });

  final BuildContext context;
  final RenderGraftLayout layout;
  final TextSelection? span;
  final Color color;
  final double strength;
  final bool ring;

  @override
  void paint(Canvas canvas, Size size) {
    final (letters, stretch) = (layout.letters, span);
    if (letters == null || stretch == null) return;
    final here = context.findRenderObject()! as RenderBox;
    final shift = here.globalToLocal(letters.localToGlobal(Offset.zero));
    final fill = Paint()..color = color.withValues(alpha: 0.22 * strength);
    final edge = Paint()
      ..color = color.withValues(alpha: strength)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    for (final line in layout.linesOf(letters, stretch)) {
      final place = RRect.fromRectAndRadius(
        line.shift(shift),
        const Radius.circular(AppSpacing.xs),
      );
      canvas.drawRRect(place, fill);
      if (ring) canvas.drawRRect(place.inflate(1), edge);
    }
  }

  @override
  bool shouldRepaint(_Place old) => true;
}
