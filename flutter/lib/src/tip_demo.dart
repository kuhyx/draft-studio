import 'dart:ui' show lerpDouble;

import 'package:design_system/design_system.dart';
import 'package:draft_studio/src/icons.dart';
import 'package:material_ui/material_ui.dart';

/// Only these actions show a moving sample; every other tip is a word.
const Set<String> demoLabels = {
  'ask',
  'rewrite',
  'change',
  'acceptHunk',
  'rejectHunk',
  'acceptAll',
  'rejectAll',
};

/// A tooltip that draws what a tap on [child] does, over one [word]. The
/// child gets no `tooltip` of its own.
class DemoTip extends StatelessWidget {
  /// Puts the sample of the action [label] over [child].
  const new({
    required this.label,
    required this.word,
    required this.child,
    super.key,
  });

  /// One of [demoLabels].
  final String label;

  /// The one word under the drawing.
  final String word;

  /// The control.
  final Widget child;

  @override
  // Else the word names a part around the control, which stays nameless.
  Widget build(BuildContext context) => MergeSemantics(
    child: RawTooltip(
      semanticsTooltip: word,
      hoverDelay: AppTip.hoverAfter,
      ignorePointer: true,
      positionDelegate: (at) => positionDependentBox(
        size: at.overlaySize,
        childSize: at.tooltipSize,
        target: at.target,
        verticalOffset: at.targetSize.height / 2 + AppSpacing.xs,
        preferBelow: false,
        margin: AppSpacing.xs,
      ),
      tooltipBuilder: (context, shown) => FadeTransition(
        opacity: shown,
        child: AppWell(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: AppSpacing.xs,
            children: [
              TipDemo(label),
              Text(word, style: Theme.of(context).textTheme.bodyMedium),
            ],
          ),
        ),
      ),
      child: child,
    ),
  );
}

/// A small looping sample of what an editing action does to a text: bars that
/// stand for words, never the user's draft.
class TipDemo extends StatefulWidget {
  /// Creates the sample of the action [label].
  const new(this.label, {super.key});

  /// One of [demoLabels].
  final String label;

  @override
  State<TipDemo> createState() => _TipDemoState();
}

class _TipDemoState extends State<TipDemo> with SingleTickerProviderStateMixin {
  late final AnimationController _loop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
    value: 1,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // With reduced motion the last frame stands still: it says enough.
    if (MediaQuery.disableAnimationsOf(context)) {
      _loop.value = 1;
    } else {
      _loop.repeat();
    }
  }

  @override
  void dispose() {
    _loop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size(224, widget.label == 'ask' ? 59.2 : 43.2),
    painter: DemoPainter(
      widget.label,
      _loop,
      Theme.of(context).colorScheme,
      context.statusColors,
    ),
  );
}

/// One moment of a sample.
typedef DemoFrame = ({
  double oldWidth,
  Color oldColor,
  double newWidth,
  Color newColor,
  double markOpacity,
  double markScale,
  Offset mark,
  Color markColor,
  double answerWidth,
});

/// Draws the sample of one action.
class DemoPainter extends CustomPainter {
  /// Creates the painter; [time] runs from 0 to 1.
  new(this.label, this.time, this.colors, this.status) : super(repaint: time);

  /// The action.
  final String label;

  /// Where in the loop the sample is.
  final Animation<double> time;

  /// The theme's colours.
  final ColorScheme colors;

  /// The colours for good and bad.
  final AppStatusColors status;

  static const double _unit = 12.8;
  static const double _word = _unit * 4;
  static const double _oldX = 8 + _word + 4;
  static const double _newX = _oldX + _word + 2.4;
  static const double _markSize = 17.6;

  /// How far a change that runs from [from] to [to] (in percent of the loop)
  /// has come at [t].
  static double _run(double t, int from, int to) =>
      Curves.easeInOut.transform(((t * 100 - from) / (to - from)).clamp(0, 1));

  /// The sample at the time [t]. It starts with the word selected and holds
  /// its end from about 70 percent on.
  DemoFrame frame(double t) {
    final picked = colors.primary.withValues(alpha: 0.45);
    final struck = status.danger.withValues(alpha: 0.7);
    final plain = colors.onSurfaceVariant.withValues(alpha: 0.6);
    DemoFrame changed({
      Color? oldColor,
      double oldWidth = _word,
      double newWidth = 0,
      Color? newColor,
      double markOpacity = 0,
      double markScale = 1,
      Offset? mark,
      Color? markColor,
      double answerWidth = 0,
    }) => (
      oldWidth: oldWidth,
      oldColor: oldColor ?? picked,
      newWidth: newWidth,
      newColor: newColor ?? status.success,
      markOpacity: markOpacity,
      markScale: markScale,
      mark: mark ?? const Offset(224 - 3.2 - _markSize, 1.6),
      markColor: markColor ?? colors.primary,
      answerWidth: answerWidth,
    );
    final bump = t < 0.35
        ? lerpDouble(0.4, 1.3, _run(t, 25, 35))!
        : lerpDouble(1.3, 1, _run(t, 35, 45))!;
    return switch (label) {
      'ask' => changed(
        mark: const Offset(_oldX + _unit * 2 - 8.8, 14.4),
        markOpacity: _run(t, 20, 35),
        markScale: lerpDouble(0.4, 1, _run(t, 20, 35))!,
        answerWidth: _unit * 7 * _run(t, 35, 70),
      ),
      'rewrite' => changed(
        oldColor: Color.lerp(picked, struck, _run(t, 25, 40)),
        newWidth: _word * _run(t, 40, 70),
      ),
      'change' => changed(
        oldColor: Color.lerp(picked, struck, _run(t, 40, 52)),
        newWidth: _word * _run(t, 52, 78),
        markOpacity: _run(t, 45, 52),
        mark: Offset(_newX - 6.4 + _word * _run(t, 52, 78), -8.8),
      ),
      'acceptHunk' || 'acceptAll' => changed(
        oldColor: struck,
        oldWidth: _word * (1 - _run(t, 40, 65)),
        newWidth: _word,
        newColor: Color.lerp(status.success, plain, _run(t, 45, 70)),
        markOpacity: _run(t, 25, 35),
        markScale: bump,
        markColor: status.success,
      ),
      _ => changed(
        oldColor: Color.lerp(struck, plain, _run(t, 45, 70)),
        newWidth: _word * (1 - _run(t, 40, 65)),
        markOpacity: _run(t, 25, 35),
        markScale: bump,
        markColor: status.danger,
      ),
    };
  }

  @override
  void paint(Canvas canvas, Size size) {
    final now = frame(time.value);
    final plain = colors.onSurfaceVariant.withValues(alpha: 0.6);
    void bar(double x, double line, double width, Color color) =>
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, 10 + line * 16, width, 7.2),
            const Radius.circular(4),
          ),
          Paint()..color = color,
        );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Offset.zero & size,
        const Radius.circular(AppRadius.sm),
      ),
      Paint()..color = colors.surfaceContainer,
    );
    final newX = _oldX + now.oldWidth + 2.4;
    void changedLine(double line) {
      bar(8, line, _word, plain);
      bar(_oldX, line, now.oldWidth, now.oldColor);
      bar(newX, line, now.newWidth, now.newColor);
      bar(newX + now.newWidth + 4, line, _unit * 3, plain);
    }

    changedLine(0);
    // Accepting or rejecting all changes every line at once.
    if (label == 'acceptAll' || label == 'rejectAll') {
      changedLine(1);
    } else {
      bar(8, 1, _unit * 9, plain);
    }
    bar(8, 2, now.answerWidth, colors.primary);
    if (now.markOpacity == 0) return;
    final center = now.mark + const Offset(_markSize / 2, _markSize / 2);
    final edge = _markSize * now.markScale;
    canvas
      ..save()
      ..translate(center.dx - edge / 2, center.dy - edge / 2);
    if (label == 'ask') {
      canvas.drawOval(
        Rect.fromLTWH(0, 0, edge, edge),
        Paint()..color = colors.surfaceContainer,
      );
    }
    IconPainter(
      switch (label) {
        'acceptHunk' || 'acceptAll' => 'check',
        'rejectHunk' || 'rejectAll' => 'x',
        _ => label,
      },
      now.markColor.withValues(alpha: now.markOpacity),
    ).paint(canvas, Size.square(edge));
    canvas.restore();
  }

  @override
  bool shouldRepaint(DemoPainter oldDelegate) =>
      label != oldDelegate.label || colors != oldDelegate.colors;
}
