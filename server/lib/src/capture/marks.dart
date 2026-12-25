/// What a shot marks: one or more aims, each outlined (box or circle) with an
/// arrow and an optional label.
///
/// kuhy, 2026-12-04: a how-to for a non-technical reader needs several big red
/// marks on one screenshot, and a circle where a box hides the thing. A shot's
/// `highlight` is
///
///     <aim>                                        one box and arrow
///     {"at": <aim>, "label"?: str, "shape"?: "box" | "circle"}
///     [<aim or mark>, ...]                         up to maxMarks, in order
///
/// Every aim must resolve to exactly one element, as a single highlight does.
library;

import 'package:draft_studio_server/src/capture/aim.dart';
import 'package:meta/meta.dart';

/// The outlines.
const shapes = ['box', 'circle'];

/// The most marks of one shot.
const maxMarks = 8;

/// The longest label.
const maxLabel = 40;

/// The keys a mark object may have.
const markKeys = {'at', 'label', 'shape'};

/// Outline [aim] as [shape], arrow to it, [label] (if any) at the arrow's tail.
@immutable
final class Mark {
  /// A mark on [aim].
  const new(this.aim, {this.label, this.shape = 'box'});

  /// What is outlined.
  final Aim aim;

  /// The text at the arrow's tail.
  final String? label;

  /// "box" or "circle".
  final String shape;

  /// The old single highlight: a box and an arrow, no label.
  bool get plain => label == null && shape == 'box';

  /// The wire shape [parseMarks] reads back (a plain mark is its bare aim).
  Object toJson() => plain
      ? aim.toJson()
      : <String, Object?>{
          'at': aim.toJson(),
          'label': ?label,
          if (shape != 'box') 'shape': shape,
        };

  @override
  bool operator ==(Object other) =>
      other is Mark &&
      other.aim == aim &&
      other.label == label &&
      other.shape == shape;

  @override
  int get hashCode => Object.hash(aim, label, shape);

  @override
  String toString() => 'Mark($aim, $label, $shape)';
}

String? _label(Object? value, String detail) {
  if (value == null) return null;
  if (value is! String) throw SpecError(detail);
  final label = pyStrip(value);
  if (label.isEmpty || label.length > maxLabel) throw SpecError(detail);
  return label;
}

Mark _mark(Object? raw, String detail) {
  if (raw is! Map<String, Object?> || !raw.containsKey('at')) {
    return Mark(parseAim(raw, detail));
  }
  final shape = raw.containsKey('shape') ? raw['shape'] : 'box';
  if (raw.keys.any((k) => !markKeys.contains(k)) || !shapes.contains(shape)) {
    throw SpecError(detail);
  }
  return Mark(
    parseAim(raw['at'], detail),
    label: _label(raw['label'], detail),
    shape: shape! as String,
  );
}

/// The marks of a `highlight` (none for null), or [SpecError] naming [detail].
List<Mark> parseMarks(Object? raw, String detail) {
  if (raw == null) return const [];
  if (raw is! List<Object?>) return [_mark(raw, detail)];
  if (raw.isEmpty || raw.length > maxMarks) throw SpecError(detail);
  return [for (final item in raw) _mark(item, detail)];
}

/// The `highlight` wire value of [marks]: null, one mark, or a list.
Object? marksJson(List<Mark> marks) => switch (marks) {
  [] => null,
  [final only] => only.toJson(),
  _ => [for (final mark in marks) mark.toJson()],
};
