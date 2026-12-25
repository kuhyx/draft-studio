/// The words that a session uses about itself.
library;

import 'dart:math';

import 'package:draft_studio/src/edits.dart';
import 'package:draft_studio/src/models.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Where the owner's text is.
enum DraftStatus {
  /// Only here; no connection was made yet.
  local,

  /// On its way.
  saving,

  /// On the PC too.
  saved,

  /// Only here: the PC did not answer. The next sync tries again.
  offline,

  /// Only here: the PC refused it. The next sync tries again.
  refused,
}

/// What the owner waits for.
enum DraftJob {
  /// An answer to his question.
  ask,

  /// Other words.
  rewrite,

  /// Claude's questions, or the first text.
  brief,

  /// The draft in Gmail.
  gmail,

  /// His own yes or no to the text.
  approve,

  /// Something to look at.
  load,

  /// A picture on its way to the PC.
  picture,
}

/// What a request to Claude is about.
typedef Target = ({Range span, String previous, List<int> revises});

/// Where a session keeps the copy on this device.
abstract interface class CopyStore {
  /// The copy at [place]; null when there is none.
  String? read(String place);

  /// Keeps [copy] at [place].
  Future<void> write(String place, String copy);
}

/// The copies in the app's preferences.
class PrefsCopyStore implements CopyStore {
  /// Keeps them in [_prefs].
  new(this._prefs);

  final SharedPreferences _prefs;

  @override
  String? read(String place) => _prefs.getString(place);

  @override
  Future<void> write(String place, String copy) =>
      _prefs.setString(place, copy);
}

/// What a request about [selection] of [text] is about. Without a selection it
/// is the whole text. Claude's open changes there belong to it: he revises
/// them.
Target targetIn(String text, List<Proposal> proposals, Range? selection) {
  var (from, to) = selection ?? (0, text.length);
  final hit = [
    for (final proposal in proposals)
      if (proposal.from == proposal.to
          ? from <= proposal.from && proposal.to <= to
          : proposal.from < to && from < proposal.to)
        proposal,
  ];
  for (final proposal in hit) {
    from = min(from, proposal.from);
    to = max(to, proposal.to);
  }
  return (
    span: (from, to),
    previous: hit.isEmpty
        ? ''
        : applySplices(text.substring(from, to), [
            for (final proposal in hit)
              Splice(
                proposal.from - from,
                proposal.to - from,
                proposal.replacement,
              ),
          ]),
    revises: [for (final proposal in hit) proposal.id],
  );
}
