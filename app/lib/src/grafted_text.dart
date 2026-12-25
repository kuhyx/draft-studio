import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/graft_layout.dart';
import 'package:draft_studio_app/src/line_keys.dart';
import 'package:draft_studio_app/src/markdown_keys.dart';
import 'package:draft_studio_app/src/text_marks.dart';
import 'package:flutter/widgets.dart';

/// The letter that stands for a graft in the text field, as in every text
/// with an object in it. It is never part of the draft.
const String graftLetter = '\uFFFC';

/// A place in the draft that moves with the edits.
class Spot {
  /// Starts at [at].
  new(this.at);

  /// Where it is now.
  int at;
}

/// The content of the text field: the draft, with one [graftLetter] for each
/// graft. In a `TextField` a widget counts as one letter; so that places on
/// the screen and in the content are the same, the content holds that letter.
///
/// Everything here but [value] counts in letters of the draft. The cursor has
/// one place at a graft, not two: behind it, where the words go that he types
/// there; at a block before it, on the line that the block belongs to.
class GraftedText extends TextEditingController {
  /// Shows [_body]; [_onType] hears what the owner made of it.
  /// [_onKey] hears of a key that changed several places at once.
  new(this._body, this._onType, [this._onKey]) : super(text: _body);

  final void Function(String body) _onType;
  final void Function(List<Splice> splices)? _onKey;

  /// Shared with the layout around the field.
  final GraftRooms rooms = GraftRooms();

  /// Places that move along with the text.
  final Set<Spot> spots = {};

  String _body;
  List<TextTint> _tints = const [];

  /// The place and the kind of each graft, in the order of the text.
  List<({int at, bool isBlock})> _grafts = const [];

  /// The draft's text.
  String get body => _body;

  /// Whether the field shows the selection itself. Without the focus it does
  /// not, and the owner must see what his question is about.
  bool showsSelection = true;

  /// The selected stretch; null when nothing is selected.
  Range? get selected {
    if (!selection.isValid) return null;
    final range = (toBody(selection.start), toBody(selection.end));
    return range.$1 == range.$2 ? null : range;
  }

  /// Where the owner writes; the start before he touched the text, as before.
  int get caret => selection.isValid ? toBody(selection.extentOffset) : 0;

  /// The place in the draft of [at] in the field.
  int toBody(int at) => _plain(text.substring(0, at)).length;

  /// The place in the field where the cursor stands for [at] in the draft.
  int toField(int at) =>
      at +
      _grafts
          .where((graft) => graft.at < at || (graft.at == at && !graft.isBlock))
          .length;

  static String _plain(String text) => text.replaceAll(graftLetter, '');

  /// Shows [body] with [tints], and with a room for each of [grafts], which
  /// must be in the order of the text. The cursor stays where it was in the
  /// words.
  void show(String body, List<TextTint> tints, List<TextGraft> grafts) {
    _tints = tints;
    _take(body, [
      for (final graft in grafts) (at: graft.at, isBlock: graft.isBlock),
    ]);
  }

  /// Takes over the text [body] that came from elsewhere.
  void follow(String body) => _take(body, null);

  /// Puts the cursor at [at].
  void moveTo(int at) => super.value = value.copyWith(
    selection: _cursor(at),
    composing: TextRange.empty,
  );

  /// Does what a key asks for.
  void press(KeyEdit edit) {
    final (:splices, :selection) = edit;
    _set(applySplices(_body, splices), splices, null);
    super.value = _value(selection, null);
    if (splices.isNotEmpty) (_onKey ?? (_) => _onType(_body))(splices);
  }

  /// What Enter or Backspace does more than one letter, when the text [now]
  /// with the cursor at [cursor] comes from one of them.
  KeyEdit? _keyOf(String now, int cursor) {
    final from = toBody(selection.start);
    final to = toBody(selection.end);
    if (cursor == from + 1 && now == _body.replaceRange(from, to, '\n')) {
      return enterKey(_body, (from, to));
    }
    return from == to &&
            cursor == from - 1 &&
            now == _body.replaceRange(cursor, from, '')
        ? backspaceKey(_body, from)
        : null;
  }

  void _take(String body, List<({int at, bool isBlock})>? grafts) {
    final splices = diffChars(_body, body);
    int moved(int at) => mapPos(splices, toBody(at), after: true);
    final TextEditingValue(:selection, :composing) = value;
    final marked = selection.isValid
        ? (moved(selection.baseOffset), moved(selection.extentOffset))
        : null;
    final typing = composing.isValid && splices.isEmpty
        ? (toBody(composing.start), toBody(composing.end))
        : null;
    _set(body, splices, grafts);
    super.value = _value(marked, typing);
  }

  void _set(
    String body,
    List<Splice> splices,
    List<({int at, bool isBlock})>? grafts,
  ) {
    for (final spot in spots) {
      spot.at = mapPos(splices, spot.at, after: true);
    }
    _body = body;
    _grafts =
        grafts ??
        [
          for (final (:at, :isBlock) in _grafts)
            // Words typed at a graft go where the cursor is.
            (at: mapPos(splices, at, after: isBlock), isBlock: isBlock),
        ];
  }

  TextEditingValue _value((int, int)? marked, Range? typing) {
    final out = StringBuffer();
    var from = 0;
    for (final (:at, isBlock: _) in _grafts) {
      out
        ..write(_body.substring(from, at))
        ..write(graftLetter);
      from = at;
    }
    out.write(_body.substring(from));
    return TextEditingValue(
      text: out.toString(),
      selection: switch (marked) {
        null => const TextSelection.collapsed(offset: -1),
        (final base, final extent) when base == extent => _cursor(base),
        (final base, final extent) => TextSelection(
          baseOffset: toField(base),
          extentOffset: toField(extent),
        ),
      },
      composing: switch (typing) {
        null => TextRange.empty,
        (final start, final end) => TextRange(
          start: toField(start),
          end: toField(end),
        ),
      },
    );
  }

  /// At the end of a line that a wide graft follows, the cursor belongs to
  /// the letter before it, not to the line of the graft.
  TextSelection _cursor(int at) => TextSelection.collapsed(
    offset: toField(at),
    affinity:
        at > 0 && _body[at - 1] != '\n' && _grafts.any((one) => one.at == at)
        ? TextAffinity.upstream
        : TextAffinity.downstream,
  );

  /// Everything the owner does in the field comes in here.
  @override
  set value(TextEditingValue next) {
    if (next.text == text) {
      super.value = next.selection.isValid && next.selection.isCollapsed
          ? next.copyWith(selection: _cursor(_step(next.selection)))
          : next;
      return;
    }
    int placeOf(int at) => _plain(next.text.substring(0, at)).length;
    final TextEditingValue(:selection, :composing) = next;
    var body = _plain(next.text);
    var marked = selection.isValid
        ? (placeOf(selection.baseOffset), placeOf(selection.extentOffset))
        : null;
    if (body == _body && value.selection.isCollapsed && marked != null) {
      // Backspace or Delete met a graft: he means the letter behind it.
      final at = caret;
      final back = selection.extentOffset < value.selection.extentOffset;
      final (from, to) = back ? (_before(at), at) : (at, _after(at));
      body = body.replaceRange(from, to, '');
      marked = (from, from);
    }
    final typing = composing.isValid
        ? (placeOf(composing.start), placeOf(composing.end))
        : null;
    if (typing == null && marked != null && this.selection.isValid) {
      final edit = _keyOf(body, marked.$2);
      if (edit != null && edit.splices.length > 1) return press(edit);
      if (edit != null) {
        body = applySplices(_body, edit.splices);
        marked = edit.selection;
      }
    }
    final splices = diffChars(_body, body);
    _set(body, splices, null);
    super.value = _value(marked, typing);
    if (splices.isNotEmpty) _onType(body);
  }

  /// Where the cursor goes that was moved to [now]. One step into a graft
  /// goes on to the letter behind it.
  int _step(TextSelection now) {
    final at = toBody(now.extentOffset);
    final home = toField(at);
    final TextSelection(:isCollapsed, :extentOffset) = value.selection;
    return switch (now.extentOffset - home) {
      -1 when isCollapsed && extentOffset == home => _before(at),
      1 when isCollapsed && extentOffset == home => _after(at),
      _ => at,
    };
  }

  int _before(int at) =>
      at - (_body.substring(0, at).characters.lastOrNull?.length ?? 0);

  int _after(int at) =>
      at + (_body.substring(at).characters.firstOrNull?.length ?? 0);

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    required bool withComposing,
    TextStyle? style,
  }) {
    final looks = [
      ..._tints,
      if (selected case final range? when !showsSelection)
        TextTint(
          range,
          TextStyle(
            backgroundColor: DefaultSelectionStyle.of(context).selectionColor,
          ),
        ),
      if (withComposing && value.isComposingRangeValid)
        TextTint((
          toBody(value.composing.start),
          toBody(value.composing.end),
        ), const TextStyle(decoration: TextDecoration.underline)),
    ];
    final cuts = {
      0,
      _body.length,
      for (final TextTint(:span) in looks) ...[span.$1, span.$2],
      for (final (:at, isBlock: _) in _grafts) at,
    }.where((at) => at <= _body.length).toList()..sort();
    final children = <InlineSpan>[];
    var next = 0;
    for (final (index, at) in cuts.indexed) {
      for (; next < _grafts.length && _grafts[next].at == at; next++) {
        children.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: GraftRoom(rooms, next, isBlock: _grafts[next].isBlock),
          ),
        );
      }
      if (index + 1 == cuts.length) break;
      children.add(
        TextSpan(
          text: _body.substring(at, cuts[index + 1]),
          style: [
            for (final TextTint(:span, :style) in looks)
              if (span.$1 <= at && at < span.$2) style,
          ].fold<TextStyle?>(null, _over),
        ),
      );
    }
    return TextSpan(style: style, children: children);
  }

  /// [top] over [below]; lines of both show.
  static TextStyle _over(TextStyle? below, TextStyle top) {
    final both = [?below?.decoration, ?top.decoration];
    return (below ?? const TextStyle())
        .merge(top)
        .copyWith(
          decoration: both.isEmpty ? null : TextDecoration.combine(both),
        );
  }
}
