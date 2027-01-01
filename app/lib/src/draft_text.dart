import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/browser.dart';
import 'package:draft_studio_app/src/draft_clips.dart';
import 'package:draft_studio_app/src/editor_keys.dart';
import 'package:draft_studio_app/src/editor_scope.dart';
import 'package:draft_studio_app/src/graft_layout.dart';
import 'package:draft_studio_app/src/grafted_text.dart';
import 'package:draft_studio_app/src/held_marks.dart';
import 'package:draft_studio_app/src/hunk_marks.dart';
import 'package:draft_studio_app/src/list_page.dart';
import 'package:draft_studio_app/src/picture_intake.dart';
import 'package:draft_studio_app/src/picture_marks.dart';
import 'package:draft_studio_app/src/selection_tools.dart';
import 'package:draft_studio_app/src/signal_marks.dart';
import 'package:draft_studio_app/src/studio.dart';
import 'package:draft_studio_app/src/text_marks.dart';
import 'package:flutter/semantics.dart' show OrdinalSortKey;
import 'package:material_ui/material_ui.dart';

/// The text field with its marks, toolbar and pictures.
class DraftText extends StatefulWidget {
  /// Shows it for [editor].
  const new(this.editor, {super.key});

  /// The open draft.
  final Editor editor;

  @override
  State<DraftText> createState() => _DraftTextState();
}

class _DraftTextState extends State<DraftText> {
  late final GraftedText _text = GraftedText(
    widget.editor.session.body.text,
    (text) => widget.editor.session.type(text),
    (splices) {
      final Tinted(:text, :claude) = widget.editor.session.body;
      widget.editor.session.restore(
        Tinted(applySplices(text, splices), carryRanges(claude, splices)),
      );
    },
  );
  final ScrollController _scroll = ScrollController();
  final GlobalKey _layout = GlobalKey();
  late final StreamSubscription<IncomingFiles> _incoming;
  late final DraftClips _clips = DraftClips(widget.editor, _text);

  /// The selection that the toolbar shows.
  Range? _selected;

  @override
  void initState() {
    super.initState();
    widget.editor.textFocus.addListener(_focused);
    _text.addListener(_select);
    widget.editor.addListener(_follow);
    _browser.clips = _clips;
    _incoming = _browser.files.listen(_receive);
  }

  Browser get _browser => widget.editor.studio.browser;

  /// An edit from elsewhere reaches the field at once, not with the next
  /// frame: a letter typed in between would take it back. The field first says
  /// where its cursor is, or the words typed next go where it was before.
  void _follow() {
    final text = widget.editor.session.body.text;
    if (text == _text.body) return;
    _browser.tellCursor();
    _text.follow(text);
  }

  void _focused() => setState(() {});

  /// Building the text moves the selection too; it then has the new one.
  bool _isBuilding = false;

  void _select() {
    if (!_isBuilding && _text.selected != _selected) setState(() {});
  }

  void _receive(IncomingFiles incoming) => unawaited(
    takePictures(
      widget.editor,
      _text,
      _layout.currentContext?.findRenderObject() as RenderGraftLayout?,
      incoming,
    ),
  );

  @override
  void dispose() {
    widget.editor.removeListener(_follow);
    widget.editor.textFocus.removeListener(_focused);
    unawaited(_incoming.cancel());
    // The next draft may be open already.
    if (_browser.clips == _clips) _browser.clips = null;
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// All grafts in the order of the text; at one place blocks come last.
  List<TextGraft> _grafts(String text) {
    final all = [
      for (final marks in [
        heldMarks(context, widget.editor),
        hunkMarks(context, widget.editor),
        signalMarks(context, widget.editor, _text.toField),
        pictureMarks(widget.editor),
      ])
        ...marks.grafts,
    ];
    final placed = [
      for (final graft in all)
        if (!graft.isBlock)
          graft
        else
          TextGraft(
            switch (text.indexOf('\n', graft.at)) {
              -1 => text.length,
              final end => end,
            },
            graft.child,
            isBlock: true,
          ),
    ].indexed.toList();
    int order((int, TextGraft) one, (int, TextGraft) two) {
      final (a, b) = (one.$2, two.$2);
      if (a.at != b.at) return a.at - b.at;
      if (a.isBlock != b.isBlock) return a.isBlock ? 1 : -1;
      return one.$1 - two.$1;
    }

    return [for (final (_, graft) in placed..sort(order)) graft];
  }

  /// Keeps [child] behind the field for a screen reader. By place alone the
  /// order would change as the text scrolls: the browser then moves the field
  /// in its page, and the field loses the focus while kuhy types.
  Widget _after(double order, Widget child) => Semantics(
    container: true,
    explicitChildNodes: true,
    sortKey: OrdinalSortKey(order),
    child: child,
  );

  @override
  Widget build(BuildContext context) {
    final editor = widget.editor;
    final body = editor.session.body;
    final grafts = _grafts(body.text);
    _isBuilding = true;
    _text
      ..showsSelection = editor.textFocus.hasFocus
      ..show(body.text, [
        for (final range in body.claude)
          TextTint(
            range,
            TextStyle(
              backgroundColor: context.statusColors.info.withValues(
                alpha: 0.11,
              ),
            ),
          ),
        ...heldMarks(context, editor).tints,
        ...hunkMarks(context, editor).tints,
      ], grafts);
    _isBuilding = false;
    final selected = _selected = _text.selected;
    final lang = editor.session.lang.trim();
    final field = Actions(
      // The page's undo knows Claude's changes too; the field's own does not.
      actions: {
        UndoTextIntent: CallbackAction<UndoTextIntent>(
          onInvoke: (_) => editor.undo(),
        ),
        RedoTextIntent: CallbackAction<RedoTextIntent>(
          onInvoke: (_) => editor.redo(),
        ),
      },
      child: Semantics(
        container: true,
        sortKey: const OrdinalSortKey(0),
        // Spelling and voices of the browser go by it. The whole tag is the
        // code: a locale in parts is written `pt_BR`.
        localeForSubtree: lang.isEmpty ? null : Locale(lang),
        // The name stays with the field, not with this node around it.
        explicitChildNodes: true,
        child: Semantics(
          label: Studio.wordsOf(context).label('editor'),
          child: EditorKeys(
            editor,
            _text,
            child: TextField(
              controller: _text,
              focusNode: editor.textFocus,
              maxLines: null,
              textDirection: directionOf(body.text),
              decoration: null,
              // The usual strut holds every line at one height; grafts are
              // taller.
              strutStyle: StrutStyle.disabled,
              scrollPhysics: const NeverScrollableScrollPhysics(),
              style: const TextStyle(fontSize: AppTextSize.body, height: 1.6),
            ),
          ),
        ),
      ),
    );
    // The shared look of a text field, drawn around the scrolling text: it
    // stays in place, and the pictures and buttons lie inside it.
    return InputDecorator(
      isFocused: editor.textFocus.hasFocus,
      expands: true,
      decoration: const InputDecoration(
        // As wide as the line of a focused field: no words run over it.
        contentPadding: EdgeInsets.symmetric(vertical: 2),
      ),
      child: Material(
        type: MaterialType.transparency,
        // Not drawn. It tells a card on the field to take the other fill: in
        // the light theme a card and a field have the same one.
        color: Theme.of(context).colorScheme.surfaceContainer,
        child: LayoutBuilder(
          builder: (context, box) => SingleChildScrollView(
            controller: _scroll,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: box.maxHeight),
              child: GraftLayout(
                key: _layout,
                rooms: _text.rooms,
                scroll: _scroll,
                field: field,
                grafts: [
                  for (final graft in grafts)
                    // A press on a graft leaves focus and selection alone.
                    TextFieldTapRegion(
                      // A graft keeps its state when others come before it.
                      key: switch (graft.child.key) {
                        null => null,
                        final key => ValueKey(key),
                      },
                      child: _after(1, graft.child),
                    ),
                ],
                anchor: selected == null ? null : _text.toField(selected.$1),
                floating: selected == null
                    ? null
                    : TextFieldTapRegion(
                        key: ValueKey((selected, body.text)),
                        child: _after(2, SelectionTools(editor, selected)),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
