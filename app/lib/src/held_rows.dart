import 'package:design_system/design_system.dart';
import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/buttons.dart';
import 'package:draft_studio_app/src/held_parts.dart';
import 'package:draft_studio_app/src/held_state.dart';
import 'package:material_ui/material_ui.dart';

/// One row for each thing the page wanted to send, each with deny and allow,
/// and the send button, which is off until every row is decided.
class HeldRows extends StatelessWidget {
  /// Shows the writes of [request].
  const new(
    this.desk,
    this.request, {
    required this.isSent,
    this.picture,
    super.key,
  });

  /// The decisions so far.
  final HeldDesk desk;

  /// What waits.
  final HeldRequest request;

  /// The decision is on its way: nothing can be pressed.
  final bool isSent;

  /// On a phone: the small picture, on top with the buttons for all rows
  /// beside it, so that these stay in view however many rows there are.
  final Widget? picture;

  @override
  Widget build(BuildContext context) {
    final picks = desk.picks(request);
    final status = context.statusColors;
    Color tone(bool? pick) => switch (pick) {
      true => status.success,
      false => status.danger,
      null => status.warning,
    };
    AppPillTone meaning(bool? pick) => switch (pick) {
      true => AppPillTone.success,
      false => AppPillTone.danger,
      null => AppPillTone.warning,
    };
    final all = !picks.contains(null);
    final rest = all || isSent;
    final rid = request.id;
    final (icon, label) = reasonOf(request.reason);
    Widget side(int index, {required bool allow}) {
      final mine = picks[index] == allow;
      return Opacity(
        opacity: picks[index] == !allow ? 0.45 : 1,
        child: LineButton(
          key: Key('pick-$rid-$index-${allow ? 'allow' : 'deny'}'),
          icon: allow ? 'check' : 'x',
          label: allow ? 'allow' : 'deny',
          tone: allow ? AppButtonTone.success : AppButtonTone.danger,
          pressed: mine,
          onPressed: isSent
              ? null
              : () => desk.toggle(request, index, allow: allow),
        ),
      );
    }

    // Wraps: beside the picture a window 320 px wide has no room for all three.
    final decisions = SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: AppSpacing.xs,
        runSpacing: AppSpacing.xs,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: AppSpacing.xs,
            children: [
              LineButton(
                key: Key('deny-rest-$rid'),
                icon: 'xAll',
                label: 'denyRest',
                tone: AppButtonTone.danger,
                onPressed: rest ? null : () => desk.rest(request, allow: false),
              ),
              LineButton(
                key: Key('allow-rest-$rid'),
                icon: 'checkAll',
                label: 'allowRest',
                tone: AppButtonTone.success,
                onPressed: rest ? null : () => desk.rest(request, allow: true),
              ),
            ],
          ),
          ExcludeSemantics(
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [for (final pick in picks) AppDot(tone: meaning(pick))],
            ),
          ),
          LineButton(
            key: Key('send-$rid'),
            icon: 'send',
            busy: isSent,
            label: 'sendGrant',
            look: LineButtonLook.primary,
            onPressed: !all || isSent ? null : () => desk.send(request),
          ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacing.sm,
      children: [
        if (picture case final small?)
          Row(
            spacing: AppSpacing.sm,
            children: [
              small,
              Expanded(child: decisions),
            ],
          ),
        for (final (index, write) in request.writes.indexed)
          AppQuote(
            key: Key('pair-$rid-$index'),
            tone: meaning(picks[index]),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: AppSpacing.xs,
                  children: [
                    HeldGlyph(icon, label, color: tone(picks[index])),
                    if (write.isPreflight)
                      const HeldGlyph('preflight', 'preflight'),
                    const Spacer(),
                    side(index, allow: false),
                    side(index, allow: true),
                  ],
                ),
                HeldDetail(
                  '${write.method} ${write.url}',
                  key: Key('detail-$rid-$index'),
                  isOpen: desk.isOpened('$rid $index'),
                  onPressed: () => desk.flip('$rid $index'),
                  methodColor: tone(picks[index]),
                ),
              ],
            ),
          ),
        if (picture == null) decisions,
      ],
    );
  }
}
