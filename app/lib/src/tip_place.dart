import 'dart:math';
import 'dart:ui';

const double _gap = 6;
const double _edge = 6;

double _clamp(double value, double low, double high) =>
    max(low, min(value, max(low, high)));

/// Where the bubble of size [tip] goes for a control at [target] in a [view].
///
/// Below the control, else above. For a finger ([above]) it is the other way
/// round, because the finger covers what is below: above, else beside, else
/// below. The bubble never leaves the view.
Offset placeTip(Rect target, Size tip, Size view, {bool above = false}) {
  final x = _clamp(
    target.center.dx - tip.width / 2,
    _edge,
    view.width - tip.width - _edge,
  );
  final y = _clamp(
    target.center.dy - tip.height / 2,
    _edge,
    view.height - tip.height - _edge,
  );
  final over = target.top - _gap - tip.height;
  final under = target.bottom + _gap;
  final fitsOver = over >= _edge;
  final fitsUnder = under + tip.height <= view.height - _edge;
  final below = Offset(
    x,
    _clamp(under, _edge, view.height - tip.height - _edge),
  );
  if (!above) return fitsUnder || !fitsOver ? below : Offset(x, over);
  if (fitsOver) return Offset(x, over);
  final right = target.right + _gap;
  if (right + tip.width <= view.width - _edge) return Offset(right, y);
  final left = target.left - _gap - tip.width;
  return left >= _edge ? Offset(left, y) : below;
}
