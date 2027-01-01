import 'dart:async';
import 'dart:math' as math;

import 'package:design_system/design_system.dart';
import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/buttons.dart';
import 'package:draft_studio_app/src/editor_scope.dart';
import 'package:draft_studio_app/src/studio.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// What the owner can do with the words he selected: ask about them, have
/// them written anew, or say how to change them. Inside an open change of
/// Claude the same buttons revise that change.
///
/// Give it a new key for each selection: an open form belongs to one.
class SelectionTools extends StatefulWidget {
  /// Shows them for [span] of the text of [editor].
  const new(this.editor, this.span, {super.key});

  /// The open draft.
  final Editor editor;

  /// The selected stretch.
  final Range span;

  @override
  State<SelectionTools> createState() => _SelectionToolsState();
}

class _SelectionToolsState extends State<SelectionTools> {
  final TextEditingController _words = TextEditingController();
  final FocusNode _focus = FocusNode();

  /// What the open form is for; null while it is closed.
  Future<DraftNotice?> Function(String words)? _send;

  DraftSession get _session => widget.editor.session;

  @override
  void dispose() {
    _words.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<DraftNotice?> _ask(String words) =>
      _session.ask(words, selection: widget.span);

  Future<DraftNotice?> _rewrite(String words) =>
      _session.rewrite(words, selection: widget.span);

  void _open(Future<DraftNotice?> Function(String words) send) {
    _words.clear();
    setState(() => _send = send);
    // The field is built in the next frame; before that nothing can take the
    // focus.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  void _submit(Future<DraftNotice?> Function(String words) send) {
    final words = _words.text.trim();
    if (words.isEmpty) return;
    setState(() => _send = null);
    unawaited(widget.editor.run(() => send(words)));
  }

  /// The page's undo keys mean the draft; in this form they mean the form.
  static final Map<ShortcutActivator, Intent> _keys = {
    for (final (control, meta) in const [(true, false), (false, true)]) ...{
      SingleActivator(LogicalKeyboardKey.keyZ, control: control, meta: meta):
          const UndoTextIntent(SelectionChangedCause.keyboard),
      SingleActivator(
        LogicalKeyboardKey.keyZ,
        control: control,
        meta: meta,
        shift: true,
      ): const RedoTextIntent(
        SelectionChangedCause.keyboard,
      ),
      SingleActivator(LogicalKeyboardKey.keyY, control: control, meta: meta):
          const RedoTextIntent(SelectionChangedCause.keyboard),
    },
  };

  @override
  Widget build(BuildContext context) {
    final width = math.min(352, MediaQuery.sizeOf(context).width * 0.7);
    return AppCard(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              LineButton(
                icon: 'ask',
                label: 'ask',
                onPressed: () => _open(_ask),
              ),
              LineButton(
                icon: 'rewrite',
                label: 'rewrite',
                onPressed: () =>
                    unawaited(widget.editor.run(() => _rewrite(''))),
              ),
              LineButton(
                icon: 'change',
                label: 'change',
                onPressed: () => _open(_rewrite),
              ),
            ],
          ),
          if (_send case final send?)
            Shortcuts(
              shortcuts: _keys,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  // Flexible: it gives way to the button in a 320 px window.
                  Flexible(
                    child: SizedBox(
                      width: width.toDouble(),
                      child: Semantics(
                        // A node of its own. Without it the card around
                        // the buttons becomes the text field, the browser
                        // moves the pressed button into it, and that takes
                        // the focus back.
                        container: true,
                        label: Studio.wordsOf(context).label('instruction'),
                        // Enter breaks the line; only the button sends.
                        child: TextField(
                          controller: _words,
                          focusNode: _focus,
                          minLines: 2,
                          maxLines: 6,
                        ),
                      ),
                    ),
                  ),
                  LineButton(
                    icon: 'send',
                    label: 'submit',
                    onPressed: () => _submit(send),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
