import 'package:draft_studio_app/src/icon_paths.dart';
import 'package:flutter/widgets.dart';

final RegExp _token = RegExp(r'[a-zA-Z]|-?\d*\.?\d+');

/// The drawing of the icon [name]; an unknown name draws the alert icon.
Path iconPath(String name) => _drawn.putIfAbsent(name, () {
  return pathOf(iconPaths[name] ?? iconPaths['alert']!);
});

/// The path of [data], the parts of one drawing split by `;`.
///
/// Throws a [FormatException] on a command the icons do not use.
Path pathOf(String data) {
  final path = Path();
  data.split(';').forEach(_Pen(path).draw);
  return path;
}

final Map<String, Path> _drawn = {};

/// Reads SVG path data into a [Path].
///
/// Knows the commands the icons use: `M L H V A C Z`, absolute and relative,
/// with repeated numbers, and `O x y r` for a circle.
class _Pen {
  new(this._path);

  final Path _path;

  void draw(String data) {
    final tokens = [for (final found in _token.allMatches(data)) found[0]!];
    var at = 0;
    var command = '';
    var (x, y) = (0.0, 0.0);
    var (startX, startY) = (0.0, 0.0);
    double next() => double.parse(tokens[at++]);

    while (at < tokens.length) {
      if (double.tryParse(tokens[at]) == null) command = tokens[at++];
      final relative = command == command.toLowerCase();
      final (fromX, fromY) = relative ? (x, y) : (0.0, 0.0);
      switch (command.toUpperCase()) {
        case 'M':
          (startX, startY) = (x, y) = (fromX + next(), fromY + next());
          _path.moveTo(x, y);
          // More numbers after a move are lines.
          command = relative ? 'l' : 'L';
        case 'L':
          (x, y) = (fromX + next(), fromY + next());
          _path.lineTo(x, y);
        case 'H':
          x = fromX + next();
          _path.lineTo(x, y);
        case 'V':
          y = fromY + next();
          _path.lineTo(x, y);
        case 'A':
          final radius = Radius.elliptical(next(), next());
          final (rotation, large, sweep) = (next(), next() == 1, next() == 1);
          (x, y) = (fromX + next(), fromY + next());
          _path.arcToPoint(
            Offset(x, y),
            radius: radius,
            rotation: rotation,
            largeArc: large,
            clockwise: sweep,
          );
        case 'C':
          final (x1, y1) = (fromX + next(), fromY + next());
          final (x2, y2) = (fromX + next(), fromY + next());
          (x, y) = (fromX + next(), fromY + next());
          _path.cubicTo(x1, y1, x2, y2, x, y);
        case 'O':
          final center = Offset(next(), next());
          _path.addOval(Rect.fromCircle(center: center, radius: next()));
        case 'Z':
          _path.close();
          (x, y) = (startX, startY);
          // It takes no numbers: one that follows belongs to no command.
          command = '';
        default:
          // Reading nothing here would never end.
          throw FormatException('unknown path command "$command"', data);
      }
    }
  }
}

/// A line icon in the colour of the [IconTheme] around it.
///
/// It says nothing to a screen reader: the control around it has the words.
class LineIcon extends StatelessWidget {
  /// Creates the icon called [name].
  const new(this.name, {this.size = 20, this.color, super.key});

  /// Which icon, as in `iconPaths`.
  final String name;

  /// Edge length in logical pixels.
  final double size;

  /// The line colour, if not the one of the [IconTheme].
  final Color? color;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(size),
    painter: IconPainter(
      name,
      color ?? IconTheme.of(context).color ?? const Color(0xFF000000),
    ),
  );
}

/// Draws one icon over the whole canvas.
class IconPainter extends CustomPainter {
  /// Creates the painter of the icon [name].
  const new(this.name, this.color);

  /// Which icon.
  final String name;

  /// The line colour.
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..scale(size.width / 24, size.height / 24)
      ..drawPath(
        iconPath(name),
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
  }

  @override
  bool shouldRepaint(IconPainter oldDelegate) =>
      name != oldDelegate.name || color != oldDelegate.color;
}
