import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// What the text and the widgets lying on it know of each other.
///
/// Buttons inside a text field would be part of its one semantics node, where
/// no screen reader finds them. So the text only keeps free rooms, and
/// [GraftLayout] puts the widgets over them.
class GraftRooms {
  List<Size> _sizes = const [];
  final Map<int, RenderGraftRoom> _shown = {};

  /// Takes the new sizes; answers the rooms that must change.
  List<RenderGraftRoom> _take(List<Size> sizes) {
    final before = _sizes;
    _sizes = sizes;
    return [
      for (final MapEntry(key: index, value: room) in _shown.entries)
        if (index < sizes.length &&
            (index >= before.length || before[index] != sizes[index]))
          room,
    ];
  }
}

/// A free room inside the text, as big as the graft with the same number.
class GraftRoom extends LeafRenderObjectWidget {
  /// Keeps room for the graft [index].
  const new(this.rooms, this.index, {required this.isBlock, super.key});

  /// Where the sizes are.
  final GraftRooms rooms;

  /// The graft's place in the list.
  final int index;

  /// Whether it takes the whole width, so that it gets a line of its own.
  final bool isBlock;

  @override
  RenderGraftRoom createRenderObject(BuildContext context) =>
      RenderGraftRoom(rooms, index, isBlock: isBlock);

  @override
  void updateRenderObject(BuildContext context, RenderGraftRoom renderObject) =>
      renderObject.show(index, isBlock: isBlock);
}

/// The render object of [GraftRoom].
class RenderGraftRoom extends RenderBox {
  /// Keeps room for the graft [_index].
  new(this._rooms, this._index, {required this._isBlock});

  final GraftRooms _rooms;
  int _index;
  bool _isBlock;

  /// Now stands for the graft [index].
  void show(int index, {required bool isBlock}) {
    if (index == _index && isBlock == _isBlock) return;
    _leave();
    _index = index;
    _isBlock = isBlock;
    _rooms._shown[index] = this;
    markNeedsLayout();
  }

  void _leave() {
    if (identical(_rooms._shown[_index], this)) _rooms._shown.remove(_index);
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _rooms._shown[_index] = this;
  }

  @override
  void detach() {
    _leave();
    super.detach();
  }

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final size = _index < _rooms._sizes.length
        ? _rooms._sizes[_index]
        : Size.zero;
    return constraints.constrain(
      _isBlock ? Size(constraints.maxWidth, size.height) : size,
    );
  }

  @override
  void performLayout() => size = computeDryLayout(constraints);
}

/// Lays the text field in a column, the grafts over their rooms in the text,
/// and a floating box above the place it is about.
class GraftLayout extends MultiChildRenderObjectWidget {
  /// Shows [field] with [grafts] over it, and [floating] at [anchor].
  new({
    required this.rooms,
    required this.scroll,
    required Widget field,
    required List<Widget> grafts,
    Widget? floating,
    this.anchor,
    super.key,
  }) : super(children: [field, ...grafts, ?floating]);

  /// Shared with the [GraftRoom]s in the field's text.
  final GraftRooms rooms;

  /// What scrolls all this: the floating box stays in view.
  final ScrollController scroll;

  /// The letter in the field that the floating box is about; null without one.
  final int? anchor;

  @override
  RenderGraftLayout createRenderObject(BuildContext context) =>
      RenderGraftLayout(rooms, scroll, anchor);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderGraftLayout renderObject,
  ) => renderObject.moveTo(anchor);
}

class _Place extends ContainerBoxParentData<RenderBox>;

/// The render object of [GraftLayout].
class RenderGraftLayout extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _Place>,
        RenderBoxContainerDefaultsMixin<RenderBox, _Place> {
  /// Creates the layout.
  new(this._rooms, this._scroll, this._anchor);

  /// Widest column, frame included: about eighty letters.
  static const double column = 720;

  /// Free space around the text, as in every text field.
  static const double inset = 12;

  /// Between the floating box and its line. At the sides the frame of the text
  /// field keeps as much free.
  static const double _gap = 4;

  final GraftRooms _rooms;
  final ScrollController _scroll;

  int? _anchor;

  /// Puts the floating box beside the letter [anchor]; null without a box.
  void moveTo(int? anchor) {
    if (anchor == _anchor) return;
    _anchor = anchor;
    markNeedsLayout();
  }

  void _scrolled() {
    if (_anchor != null) markNeedsLayout();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _scroll.addListener(_scrolled);
  }

  @override
  void detach() {
    _scroll.removeListener(_scrolled);
    super.detach();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _Place) child.parentData = _Place();
  }

  static void _put(RenderBox child, Offset offset) =>
      (child.parentData! as _Place).offset = offset;

  /// The letters themselves, somewhere inside the field.
  RenderEditable? _lettersIn(RenderObject node) {
    if (node is RenderEditable) return node;
    RenderEditable? found;
    node.visitChildren((child) => found ??= _lettersIn(child));
    return found;
  }

  /// The letters of the field; null before the first layout.
  RenderEditable? get letters => switch (firstChild) {
    null => null,
    final field => _lettersIn(field),
  };

  /// One box for each line that holds letters of [span]: [letters] has one for
  /// each style. The line of a picture, which its room fills, has no letters.
  List<Rect> linesOf(RenderEditable letters, TextSelection span) {
    final alone = [
      for (final room in _rooms._shown.values)
        if (room._isBlock)
          MatrixUtils.transformRect(
            room.getTransformTo(letters),
            Offset.zero & room.size,
          ),
    ];
    final lines = <Rect>[];
    for (final box in letters.getBoxesForSelection(span)) {
      final rect = box.toRect();
      // An empty line gives a sliver.
      if (rect.width < 2) continue;
      final middle = rect.center.dy;
      if (alone.any((room) => room.top < middle && middle < room.bottom)) {
        continue;
      }
      if (lines.isNotEmpty && lines.last.bottom > middle) {
        lines.last = lines.last.expandToInclude(rect);
      } else {
        lines.add(rect);
      }
    }
    return lines;
  }

  @override
  void performLayout() {
    final width = constraints.maxWidth;
    final inner = math.min(width, column) - 2 * inset;
    final [field, ...rest] = getChildrenAsList();
    final floating = _anchor == null ? null : rest.removeLast();
    for (final graft in rest) {
      graft.layout(BoxConstraints(maxWidth: inner), parentUsesSize: true);
    }
    // The rooms lie deep in the field, which may not be dirty itself.
    // A plain copy: the size of a box is not for boxes that are no relatives.
    final changed = _rooms._take([
      for (final graft in rest) Size.copy(graft.size),
    ]);
    if (changed.isNotEmpty) {
      invokeLayoutCallback<BoxConstraints>((_) {
        for (final room in changed) {
          room.markNeedsLayout();
        }
      });
    }
    field.layout(
      BoxConstraints(
        minWidth: inner,
        maxWidth: inner,
        minHeight: math.max(0, constraints.minHeight - 2 * inset),
      ),
      parentUsesSize: true,
    );
    _put(field, Offset((width - inner) / 2, inset));
    for (final (index, graft) in rest.indexed) {
      final room = _rooms._shown[index];
      if (room == null) continue;
      _put(
        graft,
        MatrixUtils.transformPoint(room.getTransformTo(this), Offset.zero),
      );
    }
    var bottom = field.size.height + 2 * inset;
    if (floating != null) {
      floating.layout(BoxConstraints(maxWidth: width), parentUsesSize: true);
      final place = _besideAnchor(floating.size, width, rest);
      _put(floating, place);
      bottom = math.max(bottom, place.dy + floating.size.height + _gap);
    }
    size = constraints.constrain(Size(width, bottom));
  }

  /// Above the line of the anchor, or below it when there is no room in view.
  ///
  /// The buttons in a line are taller than its letters: the box keeps off the
  /// [grafts] too, or it would catch taps meant for them.
  Offset _besideAnchor(Size box, double width, List<RenderBox> grafts) {
    final letters = this.letters!;
    final caret = MatrixUtils.transformRect(
      letters.getTransformTo(this),
      letters
              .getEndpointsForSelection(
                TextSelection.collapsed(offset: _anchor!),
              )
              .single
              .point
              .translate(0, -letters.preferredLineHeight) &
          Size(1, letters.preferredLineHeight),
    );
    var line = caret;
    for (final (index, graft) in grafts.indexed) {
      final room = _rooms._shown[index];
      if (room == null || room._isBlock) continue;
      final rect = (graft.parentData! as _Place).offset & graft.size;
      if (rect.top < caret.center.dy && caret.center.dy < rect.bottom) {
        line = line.expandToInclude(rect);
      }
    }
    final above = line.top - box.height - _gap;
    return Offset(
      math.max(0, math.min(caret.left, width - box.width)),
      above < (_scroll.hasClients ? _scroll.offset : 0)
          ? line.bottom + _gap
          : above,
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}
