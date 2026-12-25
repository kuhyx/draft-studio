import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:draft_studio_app/src/buttons.dart';
import 'package:draft_studio_app/src/status.dart';
import 'package:draft_studio_app/src/studio.dart';
import 'package:kuhy_credit/kuhy_credit.dart';
import 'package:material_ui/material_ui.dart';

/// The bar at the top of every screen: its own [lead] at the start, and at the
/// end its [tools], the status, the interface language and the author. On a
/// phone they follow one another and wrap.
class StudioBar extends StatelessWidget {
  /// Creates the bar.
  const new({
    required this.lead,
    required this.status,
    this.tools = const [],
    super.key,
  });

  /// The screen's controls at the start.
  final List<Widget> lead;

  /// The screen's controls at the end.
  final List<Widget> tools;

  /// The screen's status.
  final StatusLine status;

  @override
  Widget build(BuildContext context) {
    final phone = MediaQuery.sizeOf(context).width <= 480;
    final gap = phone ? AppSpacing.xs : AppSpacing.sm;
    Widget group(List<Widget> children) => Wrap(
      spacing: gap,
      runSpacing: gap,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: children,
    );
    final end = [
      ...tools,
      StatusSlot(status),
      LineButton(
        icon: 'globe',
        label: 'uiLocale',
        onPressed: () => unawaited(Studio.of(context).words.next()),
      ),
      ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: const KuhyCredit(below: true),
      ),
    ];
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: Theme.of(context).colorScheme.outline),
        ),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: phone ? AppSpacing.sm : AppSpacing.md,
          vertical: AppSpacing.sm,
        ),
        child: SizedBox(
          width: double.infinity,
          child: phone
              ? group([...lead, ...end])
              : Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: gap,
                  runSpacing: gap,
                  children: [group(lead), group(end)],
                ),
        ),
      ),
    );
  }
}
