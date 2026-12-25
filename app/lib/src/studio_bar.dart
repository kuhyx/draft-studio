import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:draft_studio_app/src/buttons.dart';
import 'package:draft_studio_app/src/status.dart';
import 'package:draft_studio_app/src/studio.dart';
import 'package:kuhy_credit/kuhy_credit.dart';
import 'package:material_ui/material_ui.dart';

/// The bar at the top of every screen: its own [tools], then the status, the
/// interface language and the author. On a narrow screen it wraps.
class StudioBar extends StatelessWidget {
  /// Creates the bar.
  const new({required this.tools, required this.status, super.key});

  /// The screen's controls.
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
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: gap,
            runSpacing: gap,
            children: [
              group(tools),
              group([
                StatusSlot(status),
                LineButton(
                  icon: 'globe',
                  label: 'uiLocale',
                  onPressed: () => unawaited(Studio.of(context).words.next()),
                ),
                const KuhyCredit(below: true),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}
