import 'dart:async';
import 'dart:math';

import 'package:design_system/design_system.dart';
import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/icons.dart';
import 'package:draft_studio_app/src/studio.dart';
import 'package:draft_studio_app/src/tips.dart';
import 'package:material_ui/material_ui.dart';

/// What the page is doing.
enum StatusKind {
  /// Everything is on the server.
  saved,

  /// An edit is on its way.
  unsaved,

  /// Claude, or the server, works.
  busy,

  /// The thing asked for is done.
  done,

  /// Something failed.
  error,
}

/// One state of the status slot. Two errors are never equal, so the same
/// error twice is shown twice.
class PageStatus {
  const new _(this.kind) : code = '';

  /// The error [code] happened.
  new error(this.code) : kind = StatusKind.error;

  /// Everything is on the server.
  static const saved = PageStatus._(StatusKind.saved);

  /// An edit is on its way.
  static const unsaved = PageStatus._(StatusKind.unsaved);

  /// Something works.
  static const busy = PageStatus._(StatusKind.busy);

  /// The thing asked for is done.
  static const done = PageStatus._(StatusKind.done);

  /// What the page is doing.
  final StatusKind kind;

  /// The error code, or empty.
  final String code;
}

/// Holds the status of a page.
class StatusLine extends ValueNotifier<PageStatus> {
  /// Starts as saved.
  new() : super(PageStatus.saved);

  /// Runs [body]; what it throws goes into the slot. True: it went well.
  Future<bool> guard(Future<void> Function() body) async {
    try {
      await body();
      return true;
    } on Exception catch (error) {
      fail(error is DraftApiException ? error.code : 'server');
      return false;
    }
  }

  /// Shows the error [code].
  void fail(String code) => value = PageStatus.error(code);
}

/// The status slot: a dot when saved, a spinner, a tick, or a red alert that
/// shakes and says its sentence. A lone red icon in the corner was missed.
class StatusSlot extends StatefulWidget {
  /// Shows [line].
  const new(this.line, {super.key});

  /// The status to show.
  final StatusLine line;

  /// How long an error's sentence stays up by itself.
  static const errorFor = Duration(seconds: 6);

  @override
  State<StatusSlot> createState() => _StatusSlotState();
}

class _StatusSlotState extends State<StatusSlot> with TickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );
  late final AnimationController _alarm = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 4800),
    value: 1,
  );
  final GlobalKey<TipState> _tip = GlobalKey();
  Timer? _calm;

  @override
  void initState() {
    super.initState();
    widget.line.addListener(_changed);
    WidgetsBinding.instance.addPostFrameCallback((_) => _changed());
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
    final still = MediaQuery.disableAnimationsOf(context);
    final kind = widget.line.value.kind;
    Studio.of(context).browser.mark('status', kind.name);
    if (kind == StatusKind.busy && !still) {
      _spin.repeat();
    } else {
      _spin.stop();
    }
    _calm?.cancel();
    if (kind != StatusKind.error) {
      _alarm.value = 1;
      return;
    }
    if (!still) _alarm.forward(from: 0);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _tip.currentState?.show();
      _calm = Timer(StatusSlot.errorFor, () {
        final tip = _tip.currentState;
        if (tip != null && !tip.hovered) tip.hide();
      });
    });
  }

  @override
  void dispose() {
    widget.line.removeListener(_changed);
    _calm?.cancel();
    _spin.dispose();
    _alarm.dispose();
    super.dispose();
  }

  static final Animatable<double> _shake = TweenSequence([
    for (final (from, to, weight) in const [
      (0.0, -4.0, 25.0),
      (-4.0, 4.0, 50.0),
      (4.0, 0.0, 25.0),
    ])
      TweenSequenceItem(
        tween: Tween(begin: from, end: to),
        weight: weight,
      ),
  ]);

  Widget _error(BuildContext context, String code) {
    final danger = context.statusColors.danger;
    return Tip(
      key: _tip,
      label: 'error',
      error: code,
      child: AnimatedBuilder(
        animation: _alarm,
        builder: (context, badge) {
          final now = _alarm.value;
          final ring = Curves.easeOut.transform(now == 1 ? 1 : now * 4 % 1);
          return Transform.translate(
            offset: Offset(_shake.transform(min(1, now * 12)), 0),
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: danger,
                boxShadow: [
                  BoxShadow(
                    color: danger.withValues(alpha: 0.6 * (1 - ring)),
                    spreadRadius: 12 * ring,
                  ),
                ],
              ),
              child: badge,
            ),
          );
        },
        child: Center(
          child: LineIcon('alert', color: context.statusColors.onStatus),
        ),
      ),
    );
  }

  Widget _dot(Color color) => Center(
    child: SizedBox.square(
      dimension: 8,
      child: DecoratedBox(
        decoration: BoxDecoration(shape: BoxShape.circle, color: color),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final PageStatus(:kind, :code) = widget.line.value;
    final words = Studio.wordsOf(context);
    final colors = context.statusColors;
    final failed = kind == StatusKind.error;
    return Semantics(
      container: true,
      liveRegion: failed,
      identifier: failed ? 'status-error-$code' : 'status-${kind.name}',
      label: failed ? words.error(code) : words.label(kind.name),
      child: SizedBox.square(
        dimension: 28,
        child: switch (kind) {
          StatusKind.saved => _dot(colors.success),
          StatusKind.unsaved => _dot(colors.warning),
          StatusKind.busy => Center(
            child: RotationTransition(
              turns: _spin,
              child: LineIcon(
                'spinner',
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
          ),
          StatusKind.done => Center(
            child: LineIcon('check', color: colors.success),
          ),
          StatusKind.error => _error(context, code),
        },
      ),
    );
  }
}
