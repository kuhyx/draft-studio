import 'package:draft_studio/web.dart';
import 'package:flutter/widgets.dart';

/// A look for a stretch of the text.
@immutable
class TextTint {
  /// Gives [span] the look [style].
  const new(this.span, this.style);

  /// The stretch.
  final Range span;

  /// Goes on top of the text's own style and of earlier tints.
  final TextStyle style;
}

/// Something to show inside the text that is no part of it: words Claude
/// would put in, or buttons.
@immutable
class TextGraft {
  /// Shows [child] at [at].
  const new(this.at, this.child, {this.isBlock = false});

  /// The place: before the letter with this number.
  final int at;

  /// What to show.
  final Widget child;

  /// Whether it takes a line of its own, below the line of [at].
  final bool isBlock;
}

/// What one part of the editor adds to the look of the text.
@immutable
class TextMarks {
  /// Creates the marks.
  const new({this.tints = const [], this.grafts = const []});

  /// Later ones win.
  final List<TextTint> tints;

  /// In the order of the text.
  final List<TextGraft> grafts;
}
