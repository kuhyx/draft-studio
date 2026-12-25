import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:design_system/design_system.dart';
import 'package:draft_studio_app/src/browser.dart';
import 'package:draft_studio_app/src/studio.dart';
import 'package:draft_studio_app/src/tip_demo.dart';
import 'package:draft_studio_app/src/tip_place.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// The one bubble that names the icon under the pointer.
///
/// It lies over the whole page, dialogs too, takes no clicks and is hidden
/// from screen readers: those read the control itself.
class TipLayer extends StatefulWidget {
  /// Puts the bubble over [child].
  const new({required this.child, super.key});

  /// The page.
  final Widget child;

  @override
  State<TipLayer> createState() => TipLayerState();
}

/// Shows and hides the bubble; a [Tip] calls it.
class TipLayerState extends State<TipLayer> {
  final ValueNotifier<Rect?> _at = ValueNotifier(null);
  final GlobalKey _bubble = GlobalKey();
  late Browser _browser;
  TipState? _shown;
  bool _byFinger = false;
  bool _following = false;

  /// The control the bubble now names.
  TipState? get shown => _shown;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_key);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _browser = Studio.of(context).browser;
  }

  /// The bubble is painted on a canvas and hidden from screen readers, so the
  /// tests in a real browser read it here: `data-tip`, its rect on the window.
  void _report(TipState target) {
    final box = _bubble.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final rect = MatrixUtils.transformRect(
      box.getTransformTo(null),
      Offset.zero & box.size,
    );
    final Tip(:label, :error) = target.widget;
    _browser.mark(
      'tip',
      jsonEncode({
        'label': label,
        'text': error == null
            ? Studio.wordsOf(context).tip(label)
            : Studio.wordsOf(context).error(error),
        'demo': error == null && demoLabels.contains(label),
        'l': rect.left,
        't': rect.top,
        'r': rect.right,
        'b': rect.bottom,
      }),
    );
  }

  bool _key(KeyEvent event) {
    if (event.logicalKey == LogicalKeyboardKey.escape) hide();
    return false;
  }

  /// Names [target]. [byFinger]: a finger is on it and hides what is below.
  void show(TipState target, {bool byFinger = false}) {
    _at.value = target.place;
    setState(() {
      _shown = target;
      _byFinger = byFinger;
    });
    if (!_following) _follow();
  }

  /// Hides the bubble, or only the one of [target].
  void hide([TipState? target]) {
    if (_shown == null || (target != null && target != _shown)) return;
    setState(() => _shown = null);
    _browser.mark('tip', null);
  }

  /// Moves the bubble with its control. It asks for no frame of its own:
  /// nothing moves without one.
  void _follow() {
    _following = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _following = false;
      final target = _shown;
      if (!mounted || target == null) return;
      final place = target.place;
      if (place == null) return hide();
      _report(target);
      _at.value = place;
      _follow();
    });
  }

  bool _scrolled(ScrollUpdateNotification _) {
    if (!_byFinger) hide();
    return false;
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_key);
    _at.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      NotificationListener(onNotification: _scrolled, child: widget.child),
      if (_shown case final target?)
        Positioned.fill(
          child: IgnorePointer(
            child: ExcludeSemantics(
              child: CustomSingleChildLayout(
                delegate: _Placed(_at, above: _byFinger || target.widget.above),
                child: KeyedSubtree(
                  key: _bubble,
                  child: _Bubble(
                    target.widget.label,
                    target.widget.error,
                    key: ObjectKey(target),
                  ),
                ),
              ),
            ),
          ),
        ),
    ],
  );
}

class _Placed extends SingleChildLayoutDelegate {
  new(this.at, {required this.above}) : super(relayout: at);

  final ValueNotifier<Rect?> at;
  final bool above;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(maxWidth: min(256, constraints.maxWidth - 12));

  @override
  Offset getPositionForChild(Size size, Size childSize) =>
      placeTip(at.value ?? Rect.zero, childSize, size, above: above);

  @override
  bool shouldRelayout(_Placed oldDelegate) => above != oldDelegate.above;
}

class _Bubble extends StatelessWidget {
  const new(this.label, this.error, {super.key});

  final String label;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final words = Studio.wordsOf(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final danger = context.statusColors.danger;
    final back = colors.surfaceContainerHighest;
    final code = error;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: code == null
            ? back
            : Color.alphaBlend(danger.withValues(alpha: 0.12), back),
        border: Border.all(color: code == null ? colors.outline : danger),
        borderRadius: BorderRadius.circular(AppRadius.md),
        boxShadow: [
          if (theme.brightness == Brightness.light)
            BoxShadow(
              color: AppPalette.ink.withValues(alpha: 0.16),
              offset: const Offset(0, 4),
              blurRadius: 8,
            ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: AppSpacing.xs,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: AppSpacing.xs,
          children: [
            if (code == null && demoLabels.contains(label)) TipDemo(label),
            Text(
              code == null ? words.tip(label) : words.error(code),
              softWrap: code != null,
              style: theme.textTheme.bodyMedium!.copyWith(
                fontSize: AppTextSize.label,
                height: 1.3,
                color: colors.onSurface,
                decoration: TextDecoration.none,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Gives the control [child] its bubble: on hover, on keyboard focus, and
/// while a finger stays on it. Such a long press does not act.
class Tip extends StatefulWidget {
  /// Names [child] with the tooltip word of [label].
  const new({
    required this.label,
    required this.child,
    this.error,
    this.above = false,
    super.key,
  });

  /// The key of the word.
  final String label;

  /// An error code: its sentence is shown instead of the word.
  final String? error;

  /// The bubble goes above, so what lies below stays in view.
  final bool above;

  /// The control.
  final Widget child;

  /// How long the pointer rests before the bubble opens.
  static const hoverAfter = Duration(milliseconds: 150);

  /// How long a finger stays before the bubble opens.
  static const pressAfter = Duration(milliseconds: 500);

  @override
  State<Tip> createState() => TipState();
}

/// The place of one [Tip].
class TipState extends State<Tip> {
  TipLayerState? _layer;
  Timer? _hover;
  bool _hovered = false;

  /// The pointer is on the control.
  bool get hovered => _hovered;

  /// Where the control is inside the [TipLayer], or null when it is gone.
  /// Not on the window: a very wide screen scales the whole page.
  Rect? get place {
    if (!mounted) return null;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    final page = _layer?.context.findRenderObject();
    return box.localToGlobal(Offset.zero, ancestor: page) & box.size;
  }

  /// Opens the bubble.
  void show({bool byFinger = false}) => _layer?.show(this, byFinger: byFinger);

  /// Closes the bubble if it is this one's.
  void hide() => _layer?.hide(this);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _layer = context.findAncestorStateOfType<TipLayerState>();
  }

  void _enter(PointerEnterEvent event) {
    if (event.kind != PointerDeviceKind.mouse) return;
    _hovered = true;
    _hover?.cancel();
    _hover = Timer(Tip.hoverAfter, show);
  }

  void _exit(PointerExitEvent _) {
    _hovered = false;
    _hover?.cancel();
    hide();
  }

  void _focus(bool focused) {
    if (!focused) return hide();
    // A click also moves the focus; only the keyboard needs the name.
    if (FocusManager.instance.highlightMode == FocusHighlightMode.traditional &&
        !_hovered) {
      show();
    }
  }

  @override
  void dispose() {
    _hover?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    opaque: false,
    onEnter: _enter,
    onExit: _exit,
    child: Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: _focus,
      child: RawGestureDetector(
        excludeFromSemantics: true,
        gestures: {
          LongPressGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
                () => LongPressGestureRecognizer(
                  duration: Tip.pressAfter,
                  supportedDevices: const {
                    PointerDeviceKind.touch,
                    PointerDeviceKind.stylus,
                  },
                ),
                (press) => press
                  ..onLongPressStart = ((_) => show(byFinger: true))
                  ..onLongPressEnd = ((_) => hide())
                  ..onLongPressCancel = hide,
              ),
        },
        child: widget.child,
      ),
    ),
  );
}
