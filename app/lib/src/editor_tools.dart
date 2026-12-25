import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/buttons.dart';
import 'package:draft_studio_app/src/editor_field.dart';
import 'package:draft_studio_app/src/editor_scope.dart';
import 'package:draft_studio_app/src/editor_tools_actions.dart';
import 'package:draft_studio_app/src/history_sheet.dart';
import 'package:draft_studio_app/src/icons.dart';
import 'package:draft_studio_app/src/studio.dart';
import 'package:draft_studio_app/src/studio_bar.dart';
import 'package:material_ui/material_ui.dart';

/// The bar of an open draft: back, kind and language, then undo, history and
/// what can be done with the text.
class EditorTools extends StatefulWidget {
  /// Shows it for [editor].
  const new(this.editor, {super.key});

  /// The open draft.
  final Editor editor;

  /// How long the tick stays on the WhatsApp button.
  static const flashFor = Duration(milliseconds: 1500);

  @override
  State<EditorTools> createState() => _EditorToolsState();
}

class _EditorToolsState extends State<EditorTools> {
  Timer? _flash;

  Future<void> _whatsapp() async {
    if (!await copyWhatsapp(widget.editor) || !mounted) return;
    _flash?.cancel();
    setState(() {
      _flash = Timer(EditorTools.flashFor, () => setState(() => _flash = null));
    });
  }

  @override
  void dispose() {
    _flash?.cancel();
    super.dispose();
  }

  Widget _kind(BuildContext context, String kind) {
    final label = kind == 'mail' ? 'kindMail' : 'kindText';
    return Semantics(
      container: true,
      identifier: label,
      label: Studio.wordsOf(context).label(label),
      child: LineIcon(
        kind,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final editor = widget.editor;
    final session = editor.session;
    final written = session.phase == DraftPhase.written;
    final approved = session.isApproved;
    final kind = session.server?.kind;
    void step(VoidCallback take) {
      take();
      editor.textFocus.requestFocus();
    }

    return StudioBar(
      status: editor.status,
      lead: [
        LineButton(
          icon: 'back',
          label: 'back',
          onPressed: () => editor.studio.go(null),
        ),
        if (kind != null) _kind(context, kind),
        SizedBox(
          width: 106,
          child: EditorField(
            icon: 'lang',
            label: 'lang',
            value: session.lang,
            trims: true,
            onChanged: (value) => session.setLang(value.trim()),
          ),
        ),
      ],
      tools: [
        LineButton(
          icon: 'undo',
          label: 'undo',
          onPressed: () => step(editor.undo),
        ),
        LineButton(
          icon: 'redo',
          label: 'redo',
          onPressed: () => step(editor.redo),
        ),
        LineButton(
          icon: 'history',
          label: 'history',
          onPressed: () => unawaited(showHistory(context, editor)),
        ),
        if (written) ...[
          MergeSemantics(
            child: Semantics(
              toggled: approved,
              child: LineButton(
                icon: approved ? 'approved' : 'approve',
                label: 'approve',
                tone: approved ? AppButtonTone.success : null,
                onPressed: () => unawaited(toggleApproval(editor)),
              ),
            ),
          ),
          LineButton(
            icon: 'pdf',
            label: 'exportPdf',
            onPressed: approved ? () => unawaited(downloadPdf(editor)) : null,
          ),
          LineButton(
            icon: _flash == null ? 'whatsapp' : 'check',
            label: 'copyWhatsapp',
            onPressed: approved ? () => unawaited(_whatsapp()) : null,
          ),
        ],
        if (editor.studio.hasGmail && editor.isMail)
          LineButton(
            icon: 'gmail',
            label: 'gmail',
            onPressed: () => unawaited(saveToGmail(editor)),
          ),
      ],
    );
  }
}
