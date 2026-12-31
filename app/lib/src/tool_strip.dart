import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:draft_studio_app/src/buttons.dart';
import 'package:draft_studio_app/src/status.dart';
import 'package:draft_studio_app/src/studio.dart';
import 'package:material_ui/material_ui.dart';

/// Changes the interface language.
class LocaleButton extends StatelessWidget {
  /// Creates the button.
  const new({super.key});

  @override
  Widget build(BuildContext context) => LineButton(
    icon: 'globe',
    label: 'uiLocale',
    onPressed: () => unawaited(Studio.of(context).words.next()),
  );
}

/// The controls at the foot of a draft, not over it: its own [lead] at the
/// start, and at the end its [tools], the status and the interface language.
/// On a phone they follow one another and wrap.
class ToolStrip extends StatelessWidget {
  /// Creates the strip.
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
    final end = [...tools, StatusSlot(status), const LocaleButton()];
    return AppPanel(
      child: SafeArea(
        top: false,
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
      ),
    );
  }
}
