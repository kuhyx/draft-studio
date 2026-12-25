import 'dart:math';

import 'package:design_system/design_system.dart';
import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/buttons.dart';
import 'package:draft_studio_app/src/editor_scope.dart';
import 'package:draft_studio_app/src/held_parts.dart';
import 'package:draft_studio_app/src/held_request.dart';
import 'package:draft_studio_app/src/held_state.dart';
import 'package:material_ui/material_ui.dart';

/// Claude's answers that wait for a permission or a login, one card each.
class HeldCards extends StatelessWidget {
  /// Shows it for [editor].
  const new(this.editor, {super.key});

  /// The open draft.
  final Editor editor;

  @override
  Widget build(BuildContext context) {
    final desk = HeldDesk.of(editor);
    final list = ListenableBuilder(
      listenable: desk,
      builder: (context, _) => SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppSpacing.sm,
          children: [
            for (final answer in editor.session.held.list)
              _HeldCard(editor, desk, answer, key: Key('held-${answer.id}')),
          ],
        ),
      ),
    );
    // Below the text on a phone it takes 25rem at most.
    return MediaQuery.sizeOf(context).width <= 760
        ? ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 400),
            child: list,
          )
        : list;
  }
}

class _HeldCard extends StatelessWidget {
  const new(this.editor, this.desk, this.answer, {super.key});

  final Editor editor;
  final HeldDesk desk;
  final HeldAnswer answer;

  Widget _retry(String key) {
    final busy = desk.isCalling('retry ${answer.id}');
    return LineButton(
      key: Key('$key-${answer.id}'),
      icon: busy ? 'spinner' : 'retry',
      spin: busy,
      label: 'retry',
      look: LineButtonLook.small,
      onPressed: busy ? null : () => desk.retry(answer),
    );
  }

  Widget _login(String origin) {
    final key = HeldDesk.loginKey(answer, origin);
    final waiting =
        desk.isCalling(key) || editor.session.held.isLoggingIn(answer, origin);
    final uri = Uri.tryParse(origin);
    final host = uri == null || uri.host.isEmpty
        ? origin
        : uri.hasPort
        ? '${uri.host}:${uri.port}'
        : uri.host;
    return _Shake(
      count: desk.shaken(key),
      child: Row(
        spacing: AppSpacing.sm,
        children: [
          LineButton(
            key: Key('login-$key'),
            icon: waiting ? 'spinner' : 'login',
            spin: waiting,
            label: 'login',
            look: LineButtonLook.small,
            onPressed: waiting ? null : () => desk.login(answer, origin),
          ),
          Expanded(
            child: Text(
              host,
              style: heldMono,
              textDirection: TextDirection.ltr,
            ),
          ),
          // For who is logged in already and the cookies came late.
          _retry('login-retry-$origin'),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hue = desk.hue(context, answer.id);
    final card = MouseRegion(
      onEnter: (_) => editor.litHeld.value = answer.id,
      onExit: (_) => editor.litHeld.value = null,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: BorderDirectional(start: BorderSide(color: hue, width: 4)),
        ),
        child: AppCard(
          padding: const EdgeInsets.all(AppSpacing.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacing.sm,
            children: [
              for (final request in answer.requests)
                HeldRequestView(editor, request, key: Key('req-${request.id}')),
              for (final origin in answer.logins) _login(origin),
              if (answer.isBusy)
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const HeldGlyph('hourglass', 'heldBusy'),
                    _retry('busy-retry'),
                  ],
                ),
              if (answer.failed.isNotEmpty) ...[
                for (final (shot, reason) in answer.failedShots)
                  Row(
                    spacing: AppSpacing.sm,
                    children: [
                      const HeldGlyph('imageOff', 'missingImage'),
                      Expanded(
                        child: Text(
                          '$shot $reason',
                          style: heldMono,
                          textDirection: TextDirection.ltr,
                        ),
                      ),
                    ],
                  ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    LineButton(
                      key: Key('dismiss-${answer.id}'),
                      icon: 'x',
                      label: 'close',
                      look: LineButtonLook.small,
                      onPressed: desk.isCalling('dismiss ${answer.id}')
                          ? null
                          : () => desk.dismiss(answer),
                    ),
                    _retry('failed-retry'),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
    return Semantics(
      container: true,
      explicitChildNodes: true,
      identifier: 'held-${answer.id}',
      child: card,
    );
  }
}

/// Shakes its child each time [count] grows.
class _Shake extends StatelessWidget {
  const new({required this.count, required this.child});

  final int count;
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder(
    tween: Tween<double>(begin: 0, end: count.toDouble()),
    duration: const Duration(milliseconds: 400),
    builder: (context, value, child) => Transform.translate(
      offset: Offset(6 * sin((value % 1) * 6 * pi), 0),
      child: child,
    ),
    child: child,
  );
}
