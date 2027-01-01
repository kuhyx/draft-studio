import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:draft_studio/drawings.dart';
import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/buttons.dart';
import 'package:draft_studio_app/src/editor_scope.dart';
import 'package:draft_studio_app/src/held_parts.dart';
import 'package:draft_studio_app/src/held_rows.dart';
import 'package:draft_studio_app/src/held_state.dart';
import 'package:draft_studio_app/src/studio.dart';
import 'package:draft_studio_app/src/tips.dart';
import 'package:material_ui/material_ui.dart';

/// One refused step of a screenshot: the picture, then either a row for each
/// write, or the line with one deny and one allow for a refused press.
class HeldRequestView extends StatelessWidget {
  /// Shows [request] of [editor].
  const new(this.editor, this.request, {super.key});

  /// The open draft.
  final Editor editor;

  /// What waits.
  final HeldRequest request;

  @override
  Widget build(BuildContext context) {
    final desk = HeldDesk.of(editor);
    final busy = editor.session.held.isRunning(request.id);
    final (icon, label) = reasonOf(request.reason);
    final shot = Tip(
      label: 'enlarge',
      // One button with its name: the card alone would be a nameless one.
      child: MergeSemantics(
        child: AppCard(
          key: Key('zoom-${request.id}'),
          padding: EdgeInsets.zero,
          onTap: () => unawaited(showShot(context, editor, request.id)),
          child: Semantics(
            identifier: 'enlarge',
            label: Studio.wordsOf(context).label('enlarge'),
            child: AspectRatio(
              aspectRatio: 16 / 10,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  // The bar of a loading picture would make the button a
                  // progress bar, and the web loses its id when that ends.
                  ExcludeSemantics(
                    child: ShotImage(editor, request, fit: BoxFit.cover),
                  ),
                  Align(
                    alignment: AlignmentDirectional.bottomEnd,
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.xs),
                      // The same tap as the picture, which names it already.
                      child: ExcludeFocus(
                        child: ExcludeSemantics(
                          child: IconButton(
                            style: AppButton.filled(AppButtonTone.onImage),
                            onPressed: () => unawaited(
                              showShot(context, editor, request.id),
                            ),
                            icon: const LineIcon('expand'),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    // On a phone the picture is small, so that the buttons stay in view.
    final narrow = MediaQuery.sizeOf(context).width <= 760;
    final picture = narrow ? SizedBox(width: 120, child: shot) : shot;
    final hasRows = request.writes.isNotEmpty;
    final body = hasRows
        ? HeldRows(
            desk,
            request,
            isSent: busy,
            picture: narrow ? picture : null,
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacing.sm,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: AppSpacing.sm,
                children: [
                  HeldGlyph(icon, label, color: context.statusColors.warning),
                  Expanded(
                    child: HeldDetail(
                      request.detail,
                      key: Key('detail-${request.id}'),
                      isOpen: desk.isOpened(request.id),
                      onPressed: () => desk.flip(request.id),
                    ),
                  ),
                ],
              ),
              DecisionBar(editor, request),
            ],
          );
    if (!narrow) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacing.sm,
        children: [picture, body],
      );
    }
    if (hasRows) return body;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: AppSpacing.sm,
      children: [
        picture,
        Expanded(child: body),
      ],
    );
  }
}

/// Deny and allow for a refused press.
class DecisionBar extends StatelessWidget {
  /// Decides about [request].
  const new(this.editor, this.request, {super.key});

  /// The open draft.
  final Editor editor;

  /// What waits.
  final HeldRequest request;

  @override
  Widget build(BuildContext context) {
    final desk = HeldDesk.of(editor);
    final busy = editor.session.held.isRunning(request.id);
    // Wraps: beside the picture there is no room for both in a narrow window.
    return SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.end,
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.sm,
        children: [
          LineButton(
            key: Key('deny-${request.id}'),
            icon: 'x',
            label: 'deny',
            tone: AppButtonTone.danger,
            onPressed: busy ? null : () => desk.decide(request, [false]),
          ),
          LineButton(
            key: Key('grant-${request.id}'),
            icon: 'check',
            busy: busy,
            label: 'allow',
            tone: AppButtonTone.success,
            onPressed: busy ? null : () => desk.decide(request, [true]),
          ),
        ],
      ),
    );
  }
}

/// The picture of the page as [request] found it.
class ShotImage extends StatelessWidget {
  /// Loads the picture of [request].
  const new(this.editor, this.request, {required this.fit, super.key});

  /// The open draft.
  final Editor editor;

  /// Whose picture.
  final HeldRequest request;

  /// How it fills its place.
  final BoxFit fit;

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: editor.session.held.shot(request),
    builder: (context, snapshot) => switch (snapshot) {
      AsyncSnapshot(data: final bytes?) => Image.memory(
        bytes,
        fit: fit,
        alignment: Alignment.topCenter,
        gaplessPlayback: true,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => const Center(child: LineIcon('imageOff')),
      ),
      AsyncSnapshot(connectionState: ConnectionState.waiting) => const Center(
        child: AppProgress(),
      ),
      _ => const Center(child: LineIcon('imageOff')),
    },
  );
}

/// Shows the large picture of request [id]. A request with rows is decided on
/// its rows only: an allow for all of it here would undo a row's deny. It
/// closes by itself when the request no longer waits.
Future<void> showShot(BuildContext context, Editor editor, String id) async {
  final desk = HeldDesk.of(editor)..zoomed = id;
  await showDialog<void>(
    context: context,
    builder: (_) => _ShotView(editor, desk, id),
  );
  if (desk.zoomed == id) desk.zoomed = null;
}

class _ShotView extends StatefulWidget {
  const new(this.editor, this.desk, this.id);

  final Editor editor;
  final HeldDesk desk;
  final String id;

  @override
  State<_ShotView> createState() => _ShotViewState();
}

class _ShotViewState extends State<_ShotView> {
  late final Listenable _changes = Listenable.merge([
    widget.editor,
    widget.desk,
  ]);
  bool _closing = false;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _changes,
    builder: (context, _) {
      final request = [
        for (final answer in widget.editor.session.held.list)
          for (final request in answer.requests)
            if (request.id == widget.id) request,
      ].firstOrNull;
      if (request == null || widget.desk.zoomed != widget.id) {
        _close();
        return const SizedBox.shrink();
      }
      return AlertDialog(
        insetPadding: const EdgeInsets.all(AppSpacing.md),
        contentPadding: const EdgeInsets.all(AppSpacing.sm),
        content: SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: AppSpacing.sm,
            children: [
              Align(
                alignment: AlignmentDirectional.centerEnd,
                // The focus starts here, so that no Enter allows anything.
                child: LineButton(
                  icon: 'x',
                  label: 'close',
                  autofocus: true,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
              Flexible(
                child: InteractiveViewer(
                  child: ShotImage(widget.editor, request, fit: BoxFit.contain),
                ),
              ),
              if (request.writes.isEmpty) DecisionBar(widget.editor, request),
            ],
          ),
        ),
      );
    },
  );

  void _close() {
    if (_closing) return;
    _closing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Already on its way out (the close button): a second pop would take the
      // editor's page with it and leave the window empty.
      if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
        Navigator.of(context).pop();
      }
    });
  }
}
