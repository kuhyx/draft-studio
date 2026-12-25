import 'dart:math' as math;

import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/browser.dart';
import 'package:draft_studio_app/src/editor_keys.dart';
import 'package:draft_studio_app/src/editor_scope.dart';
import 'package:draft_studio_app/src/grafted_text.dart';
import 'package:draft_studio_app/src/line_keys.dart';
import 'package:draft_studio_app/src/markdown_links.dart';

final _newLine = RegExp(r'\r\n?');
final _address = RegExp(r'(https?://|mailto:|xmpp:|www\.)');

/// Copy, cut and paste in the text of a draft. The field holds letters that
/// stand for widgets; they never reach the clipboard. With nothing selected
/// the whole line is copied, and comes back above the current one.
class DraftClips implements TextClips {
  /// Serves the field of [_text].
  new(this._editor, this._text);

  final Editor _editor;
  final GraftedText _text;

  /// The line copied last, when it was copied without a selection.
  String? _line;

  @override
  String? copy({required bool isCut}) {
    if (!_editor.textFocus.hasFocus) return null;
    final body = _text.body;
    final selected = _text.selected;
    final (from, to) =
        selected ?? (lineStart(body, _text.caret), lineEnd(body, _text.caret));
    final clip = body.substring(from, to);
    _line = selected == null ? clip : null;
    if (isCut) {
      final end = selected == null ? math.min(body.length, to + 1) : to;
      _change((from, end), '');
    }
    return clip;
  }

  @override
  bool paste(String text) {
    if (!_editor.textFocus.hasFocus) return false;
    final clip = text.replaceAll(_newLine, '\n').replaceAll(graftLetter, '');
    final selected = _text.selected;
    if (selected == null && clip == _line) {
      final start = lineStart(_text.body, _text.caret);
      _change((start, start), '$clip\n', cursor: _text.caret);
    } else if (clip.isEmpty) {
      return false;
    } else if (selected != null &&
        _address.matchAsPrefix(clip) != null &&
        canLink(_text.body, selected)) {
      _link(selected, clip);
    } else {
      _change(selected ?? (_text.caret, _text.caret), clip);
    }
    return true;
  }

  /// Makes the words at [range] a link to [address].
  void _link(Range range, String address) {
    final target = address.startsWith('www.') ? 'https://$address' : address;
    final (from, to) = range;
    pressIn(_editor, _text, (
      splices: [Splice(from, from, '['), Splice(to, to, ']($target)')],
      selection: (from + 1, to + 1),
    ));
  }

  /// Puts [insert] at [range]; the cursor goes behind it, or as far behind
  /// [cursor] as the text grew.
  void _change(Range range, String insert, {int? cursor}) {
    final at = (cursor ?? range.$1) + insert.length;
    pressIn(_editor, _text, (
      splices: [Splice(range.$1, range.$2, insert)],
      selection: (at, at),
    ));
  }
}
