import 'dart:async';
import 'dart:math' as math;

import 'package:design_system/design_system.dart';
import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/ask_cards.dart';
import 'package:draft_studio_app/src/brief_form.dart';
import 'package:draft_studio_app/src/draft_text.dart';
import 'package:draft_studio_app/src/editor_marks.dart';
import 'package:draft_studio_app/src/editor_scope.dart';
import 'package:draft_studio_app/src/editor_tools.dart';
import 'package:draft_studio_app/src/held_cards.dart';
import 'package:draft_studio_app/src/intake_form.dart';
import 'package:draft_studio_app/src/mail_fields.dart';
import 'package:draft_studio_app/src/studio.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// One draft: its text with all that Claude and the owner do to it.
class EditorPage extends StatefulWidget {
  /// Creates the screen.
  const new({required this.id, super.key});

  /// The draft.
  final String id;

  @override
  State<EditorPage> createState() => _EditorPageState();
}

class _EditorPageState extends State<EditorPage> {
  Editor? _editor;
  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    unawaited(_open(Studio.of(context)));
  }

  Future<void> _open(Studio studio) async {
    final desk = await studio.open(widget.id);
    if (!mounted) return await desk.close();
    final editor = Editor(desk: desk, studio: studio);
    setState(() => _editor = editor);
    await desk.connect();
    // Whoever reads the page by its words must find them.
    await studio.words.loaded;
    if (!mounted) return;
    editor.addListener(_mark);
    _mark();
    studio.browser.mark('ready', '1');
  }

  void _mark() => markEditor(_editor!);

  @override
  void dispose() {
    if (_editor case final editor?) {
      editor.removeListener(_mark);
      unmarkEditor(editor);
      editor.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: switch (_editor) {
      null => const SizedBox.shrink(),
      final editor => ListenableBuilder(
        listenable: editor,
        builder: (context, _) => EditorLayout(editor),
      ),
    },
  );
}

/// Puts the parts of the editor in their places.
class EditorLayout extends StatelessWidget {
  /// Lays out the parts for [editor].
  const new(this.editor, {super.key});

  /// The open draft.
  final Editor editor;

  Widget _keys(Widget child) => CallbackShortcuts(
    bindings: {
      for (final (control, meta) in const [(true, false), (false, true)]) ...{
        SingleActivator(LogicalKeyboardKey.keyZ, control: control, meta: meta):
            editor.undo,
        SingleActivator(
          LogicalKeyboardKey.keyZ,
          control: control,
          meta: meta,
          shift: true,
        ): editor.redo,
        SingleActivator(LogicalKeyboardKey.keyY, control: control, meta: meta):
            editor.redo,
      },
    },
    child: child,
  );

  Widget _work({required bool narrow, required double width}) {
    final session = editor.session;
    final side = session.held.list.isNotEmpty
        ? HeldCards(editor)
        : session.asks.isNotEmpty
        ? AskCards(editor)
        : null;
    // The text keeps its place in the tree, so it keeps cursor and focus.
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: LayoutBuilder(
        builder: (context, box) => Flex(
          direction: narrow ? Axis.vertical : Axis.horizontal,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppSpacing.md,
          children: [
            Expanded(
              child: _keys(
                AppCard(padding: EdgeInsets.zero, child: DraftText(editor)),
              ),
            ),
            // Only as high as they need: the rest is for the text.
            if (side != null && narrow)
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: math.min(400, box.maxHeight / 2),
                ),
                child: side,
              ),
            if (side != null && !narrow)
              SizedBox(width: (width * 0.3).clamp(256, 384), child: side),
          ],
        ),
      ),
    );
  }

  Widget _form(Widget form) => SingleChildScrollView(
    child: Column(
      children: [
        form,
        if (editor.session.held.list.isNotEmpty)
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: HeldCards(editor),
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        EditorTools(editor),
        if (editor.isMail) MailFields(editor),
        if (editor.session.startedBy case final by?)
          AnsweredByLabel(by, languageCode: 'en'),
        Expanded(
          child: switch (editor.session.phase) {
            DraftPhase.unknown => const SizedBox.shrink(),
            DraftPhase.brief => _form(BriefForm(editor)),
            DraftPhase.intake => _form(IntakeForm(editor)),
            DraftPhase.written => _work(narrow: width <= 760, width: width),
          },
        ),
      ],
    );
  }
}
