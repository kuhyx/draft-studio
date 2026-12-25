import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/block_keys.dart';
import 'package:draft_studio_app/src/editor_scope.dart';
import 'package:draft_studio_app/src/grafted_text.dart';
import 'package:draft_studio_app/src/line_keys.dart';
import 'package:draft_studio_app/src/selection_steps.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Makes [edit] in the field of [text] and keeps the cursor in view.
void pressIn(Editor editor, GraftedText text, KeyEdit edit) {
  text.press(edit);
  editor.textFocus.context
      ?.findAncestorStateOfType<EditableTextState>()
      ?.bringIntoView(text.selection.extent);
}

typedef _Command = KeyEdit? Function(String text, Range selection);

/// The keys of the draft's text that a plain text field does not know.
class EditorKeys extends StatefulWidget {
  /// Listens to the keys that [child], the field of [text], gets.
  const new(this.editor, this.text, {required this.child, super.key});

  /// The open draft.
  final Editor editor;

  /// What the field shows.
  final GraftedText text;

  /// The field.
  final Widget child;

  @override
  State<EditorKeys> createState() => _EditorKeysState();
}

class _EditorKeysState extends State<EditorKeys> {
  final SelectionSteps _steps = SelectionSteps();
  late String _body = widget.text.body;
  late Range _selection = _now;

  Range get _now {
    final TextSelection(:isValid, :baseOffset, :extentOffset) =
        widget.text.selection;
    return isValid
        ? (widget.text.toBody(baseOffset), widget.text.toBody(extentOffset))
        : (0, 0);
  }

  @override
  void initState() {
    super.initState();
    widget.text.addListener(_watch);
  }

  @override
  void dispose() {
    widget.text.removeListener(_watch);
    super.dispose();
  }

  void _watch() {
    final now = _now;
    if (widget.text.body != _body) {
      _body = widget.text.body;
      _steps.clear();
    } else if (now != _selection) {
      _steps.moved(_selection, widget.editor.session.clock());
    }
    _selection = now;
  }

  /// [selection] without a step of its own.
  void _show(Range selection) {
    _selection = selection;
    _press((splices: [], selection: selection));
  }

  void _press(KeyEdit edit) => pressIn(widget.editor, widget.text, edit);

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent || widget.text.value.composing.isValid) {
      return KeyEventResult.ignored;
    }
    final keys = HardwareKeyboard.instance;
    final isMac = defaultTargetPlatform == TargetPlatform.macOS;
    final held = [
      if (isMac ? keys.isMetaPressed : keys.isControlPressed) 'Mod',
      if (isMac ? keys.isControlPressed : keys.isAltPressed) 'Alt',
      if (keys.isShiftPressed) 'Shift',
      // On a Mac only the keys that move lines are on the real Alt.
      if (isMac ? keys.isAltPressed : keys.isMetaPressed) 'Other',
    ].join(' ');
    final name = _names[event.logicalKey] ?? _places[event.physicalKey];
    final pressed = isMac && (name == 'Up' || name == 'Down')
        ? '${held.replaceAll('Other', 'Alt')} $name'
        : '$held $name';
    if (pressed == 'Mod U') {
      switch (_steps.back(_now)) {
        case null:
          widget.editor.undo();
        case final before:
          _show(before);
      }
      return KeyEventResult.handled;
    }
    if (pressed == (isMac ? 'Mod Shift U' : 'Alt U')) {
      switch (_steps.forward(_now)) {
        case null:
          widget.editor.redo();
        case final behind:
          _show(behind);
      }
      return KeyEventResult.handled;
    }
    if (pressed case 'Mod Alt Up' || 'Mod Alt Down') {
      final (_, at) = _now;
      final body = widget.text.body;
      final isDown = name == 'Down';
      // The old editor added a cursor on the next line, if there is one. With
      // one cursor at most that one took the place of the first.
      if ((isDown ? body.substring(at) : body.substring(0, at)).contains(
        '\n',
      )) {
        Actions.invoke(
          widget.editor.textFocus.context!,
          ExtendSelectionVerticallyToAdjacentLineIntent(
            forward: isDown,
            collapseSelection: true,
          ),
        );
      }
      return KeyEventResult.handled;
    }
    final edit = _commands[pressed]?.call(widget.text.body, _now);
    if (edit == null) return KeyEventResult.ignored;
    _press(edit);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) =>
      Focus(canRequestFocus: false, onKeyEvent: _onKey, child: widget.child);
}

/// The keys by what they write; with Shift some write another sign.
final Map<LogicalKeyboardKey, String> _names = {
  LogicalKeyboardKey.arrowUp: 'Up',
  LogicalKeyboardKey.arrowDown: 'Down',
  LogicalKeyboardKey.arrowLeft: 'Left',
  LogicalKeyboardKey.arrowRight: 'Right',
  LogicalKeyboardKey.enter: 'Enter',
  LogicalKeyboardKey.numpadEnter: 'Enter',
  LogicalKeyboardKey.escape: 'Escape',
  LogicalKeyboardKey.bracketLeft: '[',
  LogicalKeyboardKey.bracketRight: ']',
  LogicalKeyboardKey.slash: '/',
  LogicalKeyboardKey.backslash: 'Bracket',
  LogicalKeyboardKey.bar: 'Bracket',
  // On many keyboards one of these has the place of a bracket. They have no
  // command here, so that the browser still zooms with them.
  LogicalKeyboardKey.add: '+',
  LogicalKeyboardKey.equal: '=',
  LogicalKeyboardKey.keyA: 'A',
  LogicalKeyboardKey.keyI: 'I',
  LogicalKeyboardKey.keyK: 'K',
  LogicalKeyboardKey.keyL: 'L',
  LogicalKeyboardKey.keyU: 'U',
};

/// The keys by their place, for a layout that has other signs there.
final Map<PhysicalKeyboardKey, String> _places = {
  PhysicalKeyboardKey.bracketLeft: '[',
  PhysicalKeyboardKey.bracketRight: ']',
  PhysicalKeyboardKey.backslash: 'Bracket',
};

final Map<String, _Command> _commands = {
  'Alt Up': (text, at) => moveLines(text, at, isDown: false),
  'Alt Down': (text, at) => moveLines(text, at, isDown: true),
  'Alt Shift Up': (text, at) => copyLines(text, at, isDown: false),
  'Alt Shift Down': (text, at) => copyLines(text, at, isDown: true),
  'Mod Shift K': deleteLines,
  'Mod Enter': openLine,
  'Shift Enter': breakLine,
  'Alt L': selectLines,
  'Mod [': unindentLines,
  'Mod ]': indentLines,
  'Mod /': commentLines,
  'Alt Shift A': commentWords,
  ' Escape': dropSelection,
  'Mod Shift Bracket': jumpToBracket,
  'Mod I': selectAround,
  'Alt Left': (text, at) => moveByBlock(text, at, isForward: false),
  'Alt Right': (text, at) => moveByBlock(text, at, isForward: true),
  'Alt Shift Left': (text, at) =>
      moveByBlock(text, at, isForward: false, isSelecting: true),
  'Alt Shift Right': (text, at) =>
      moveByBlock(text, at, isForward: true, isSelecting: true),
};
