import 'package:design_system/design_system.dart';
import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/editor_scope.dart';
import 'package:draft_studio_app/src/icons.dart';
import 'package:draft_studio_app/src/studio.dart';
import 'package:draft_studio_app/src/text_marks.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// The pictures that the text of [editor] names, each under its line. Only
/// the draft's own ones: a text never makes the page load anything else.
TextMarks pictureMarks(Editor editor) => TextMarks(
  grafts: [
    for (final (index, (:name, :alt, :lineEnd)) in pictureRefs(
      editor.session.body.text,
    ).indexed)
      TextGraft(
        lineEnd,
        _Picture(editor.session, name, alt, key: ValueKey((name, index))),
        isBlock: true,
      ),
  ],
);

class _Picture extends StatelessWidget {
  const new(this.session, this.name, this.alt, {super.key});

  final DraftSession session;
  final String name;
  final String alt;

  @override
  Widget build(BuildContext context) => isPictureName(name)
      ? FutureBuilder<Uint8List?>(
          future: session.picture(name),
          builder: (_, now) => switch (now) {
            AsyncSnapshot(:final data?) => ClipRRect(
              borderRadius: BorderRadius.circular(AppSpacing.xs),
              child: Image.memory(
                data,
                semanticLabel: alt,
                errorBuilder: (_, _, _) => const _Missing(),
              ),
            ),
            AsyncSnapshot(hasError: true) ||
            AsyncSnapshot(
              connectionState: ConnectionState.done,
            ) => const _Missing(),
            // Nothing broken may flash before it is there.
            _ => const SizedBox.shrink(),
          },
        )
      : const _Missing();
}

/// A picture that the draft does not have never looks like one: a red dashed
/// frame (kuhy: "fake images are worse than no image at all").
class _Missing extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final danger = context.statusColors.danger;
    return Semantics(
      container: true,
      image: true,
      identifier: 'missingImage',
      label: Studio.wordsOf(context).label('missingImage'),
      child: CustomPaint(
        painter: _Dashes(danger),
        child: SizedBox(
          width: 192,
          height: 96,
          child: Center(child: LineIcon('imageOff', size: 40, color: danger)),
        ),
      ),
    );
  }
}

class _Dashes extends CustomPainter {
  const new(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final frame = RRect.fromRectAndRadius(
      (Offset.zero & size).deflate(1),
      const Radius.circular(AppSpacing.xs),
    );
    canvas.drawRRect(frame, Paint()..color = color.withValues(alpha: 0.08));
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    for (final edge in (Path()..addRRect(frame)).computeMetrics()) {
      for (var at = 0.0; at < edge.length; at += 10) {
        canvas.drawPath(edge.extractPath(at, at + 6), line);
      }
    }
  }

  @override
  bool shouldRepaint(_Dashes old) => old.color != color;
}
