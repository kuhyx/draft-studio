import 'package:draft_studio/web.dart';

/// The selections since the last change of the text, so that he gets one back
/// that a wrong click took away.
class SelectionSteps {
  /// Two moves closer together are one step.
  static const joinWithin = Duration(milliseconds: 500);

  final List<Range> _past = [];
  final List<Range> _next = [];
  DateTime? _last;

  static bool _isEmpty(Range one) => one.$1 == one.$2;

  /// The selection was [old] until [at].
  void moved(Range old, DateTime at) {
    final last = _last;
    _last = at;
    _next.clear();
    final isSame =
        last != null &&
        at.difference(last) < joinWithin &&
        _past.isNotEmpty &&
        _isEmpty(_past.last) == _isEmpty(old);
    if (!isSame) _past.add(old);
  }

  /// The text changed: the old places are gone.
  void clear() {
    _past.clear();
    _next.clear();
    _last = null;
  }

  /// The selection before [now]; null when there is none.
  Range? back(Range now) => _go(_past, _next, now);

  /// The selection that [back] left.
  Range? forward(Range now) => _go(_next, _past, now);

  Range? _go(List<Range> from, List<Range> to, Range now) {
    if (from.isEmpty) return null;
    to.add(now);
    _last = null;
    return from.removeLast();
  }
}
