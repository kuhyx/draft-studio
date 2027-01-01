/// The text field's content, with the marks that belong to it.
library;

import 'package:design_system/design_system.dart';
import 'package:draft_studio/src/draft_session.dart';
import 'package:draft_studio/src/edits.dart';
import 'package:material_ui/material_ui.dart';

/// Shows the text of a [DraftSession]: Claude's words in a tint, the places
/// of his open changes underlined, and the selection also while the owner
/// types a question elsewhere.
class DraftTextController extends TextEditingController {
  /// Creates the content. The field has the focus as [focus] says.
  new(this._session, this._focus) : super(text: _session.body.text) {
    _session.addListener(_follow);
    _focus.addListener(notifyListeners);
  }

  final DraftSession _session;
  final FocusNode _focus;

  /// The selected stretch; null when nothing is selected.
  Range? get selected => selection.isValid && !selection.isCollapsed
      ? (selection.start, selection.end)
      : null;

  /// Where the owner writes; the end before he touched the text.
  int get caret => selection.isValid ? selection.end : text.length;

  /// Takes over what changed outside the field; the cursor stays where it was
  /// in the words.
  void _follow() {
    final now = _session.body.text;
    if (now == text) return notifyListeners();
    final splices = diffChars(text, now);
    value = TextEditingValue(
      text: now,
      selection: selection.isValid
          ? TextSelection(
              baseOffset: mapPos(splices, selection.baseOffset, after: true),
              extentOffset: mapPos(
                splices,
                selection.extentOffset,
                after: true,
              ),
            )
          : const TextSelection.collapsed(offset: -1),
    );
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    required bool withComposing,
    TextStyle? style,
  }) {
    // The field may hold a letter that the session hears of a moment later.
    if (text != _session.body.text) {
      return super.buildTextSpan(
        context: context,
        withComposing: withComposing,
        style: style,
      );
    }
    final claude = _session.body.claude;
    final open = [for (final proposal in _session.proposals) proposal.span];
    final marked = [if (!_focus.hasFocus) ?selected];
    final typing = [
      if (withComposing && value.isComposingRangeValid)
        (value.composing.start, value.composing.end),
    ];
    final cuts = {
      0,
      text.length,
      for (final (from, to) in [...claude, ...open, ...marked, ...typing]) ...[
        from,
        to,
      ],
    }.toList()..sort();
    final theme = Theme.of(context);
    return TextSpan(
      style: style,
      children: [
        for (var i = 0; i + 1 < cuts.length; i++)
          TextSpan(
            text: text.substring(cuts[i], cuts[i + 1]),
            style: _style(
              theme,
              isClaude: _holds(claude, cuts[i]),
              isOpen: _holds(open, cuts[i]),
              isMarked: _holds(marked, cuts[i]),
              isTyping: _holds(typing, cuts[i]),
            ),
          ),
      ],
    );
  }

  bool _holds(List<Range> ranges, int at) =>
      ranges.any((range) => range.$1 <= at && at < range.$2);

  TextStyle _style(
    ThemeData theme, {
    required bool isClaude,
    required bool isOpen,
    required bool isMarked,
    required bool isTyping,
  }) => TextStyle(
    color: isClaude ? theme.colorScheme.primary : null,
    backgroundColor: isMarked
        ? theme.colorScheme.primary.withValues(alpha: 0.25)
        : null,
    decoration: isOpen || isTyping ? TextDecoration.underline : null,
    decorationColor: isOpen
        ? theme.extension<AppStatusColors>()?.warning
        : null,
    decorationStyle: isOpen ? TextDecorationStyle.wavy : null,
  );

  @override
  void dispose() {
    _session.removeListener(_follow);
    _focus.removeListener(notifyListeners);
    super.dispose();
  }
}
