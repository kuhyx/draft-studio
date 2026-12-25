/// A short mark on a place of the text when Claude's answer did not land as it
/// was sent, so that nothing is dropped silently. Your own edit inside such a
/// place stays silent: you made that change yourself.
library;

import 'dart:async';
import 'dart:math';

import 'package:draft_studio/src/edits.dart';
import 'package:draft_studio/src/models.dart';
import 'package:draft_studio/src/notice.dart';
import 'package:flutter/foundation.dart';

/// Why a place is marked.
enum SignalKind {
  /// The proposal shows, but a picture in it was cut out.
  stripped,

  /// The answer lay over another proposal and was dropped.
  overlap,

  /// A revision came for a proposal that the owner had rejected.
  gone,

  /// The request itself failed; stays longer, so that it is never missed.
  failed,
}

/// What the server's answer to a request for other words should show.
SignalKind? signalOf(Object? json) => switch (json) {
  {'held': _} || {'outcome': 'stale'} => null,
  {'outcome': 'overlap'} => SignalKind.overlap,
  {'outcome': 'gone'} => SignalKind.gone,
  {'partial': true} ||
  {'stripped': [_, ...]} ||
  {'dropped': [_, ...]} => SignalKind.stripped,
  _ => null,
};

/// One mark.
@immutable
class Signal {
  /// Creates the mark.
  const new({
    required this.id,
    required this.kind,
    required this.start,
    required this.end,
  });

  /// Tells one mark from the next.
  final int id;

  /// Why it is there.
  final SignalKind kind;

  /// Start of the place.
  final int start;

  /// End of the place.
  final int end;
}

/// A place that a running request is about.
class Watched {
  new _(this.span);

  /// Where it lies now.
  Range span;

  /// Whether an edit touched it since.
  bool touched = false;
}

Range _carry(Range span, List<Splice> splices) {
  final from = mapPos(splices, span.$1, after: true);
  return (from, max(from, mapPos(splices, span.$2, after: false)));
}

/// The marks of one text. They move with its edits and go by themselves.
class Signals extends ChangeNotifier implements ValueListenable<List<Signal>> {
  /// Starts on [_text].
  new(this._text);

  /// How long a mark stays.
  static const shown = Duration(milliseconds: 2400);

  /// How long a [SignalKind.failed] one stays.
  static const failedShown = Duration(seconds: 6);

  String _text;
  List<Signal> _all = const [];
  final Set<Watched> _watched = {};
  final Set<Timer> _timers = {};
  int _next = 0;
  bool _closed = false;

  @override
  List<Signal> get value => _all;

  /// The text is now [text]: everything moves along.
  void follow(String text) {
    final splices = diffChars(_text, text);
    _text = text;
    if (splices.isEmpty) return;
    for (final place in _watched) {
      if (splices.any((s) => s.from < place.span.$2 && s.to > place.span.$1)) {
        place.touched = true;
      }
      place.span = _carry(place.span, splices);
    }
    if (_all.isEmpty) return;
    _all = [
      for (final Signal(:id, :kind, :start, :end) in _all)
        if (_carry((start, end), splices) case (final from, final to))
          Signal(id: id, kind: kind, start: from, end: to),
    ];
    notifyListeners();
  }

  /// Marks [span] of the text for a while.
  void pulse(SignalKind kind, Range span) {
    if (_closed) return;
    final id = _next++;
    final end = min(span.$2, _text.length);
    _all = [
      ..._all,
      Signal(id: id, kind: kind, start: min(span.$1, end), end: end),
    ];
    late final Timer timer;
    timer = Timer(kind == SignalKind.failed ? failedShown : shown, () {
      _timers.remove(timer);
      _all = [
        for (final signal in _all)
          if (signal.id != id) signal,
      ];
      notifyListeners();
    });
    _timers.add(timer);
    notifyListeners();
  }

  /// Runs [request] about [span] of [text], and marks the place when it fails.
  Future<DraftNotice?> watch(
    Range span,
    String text,
    Future<DraftNotice?> Function(Watched at) request,
  ) async {
    final at = Watched._(_carry(span, diffChars(text, _text)));
    _watched.add(at);
    final notice = await request(at);
    _watched.remove(at);
    const failures = {
      DraftNotice.claude,
      DraftNotice.failed,
      DraftNotice.offline,
    };
    if (failures.contains(notice) && !at.touched) {
      pulse(SignalKind.failed, at.span);
    }
    return notice;
  }

  /// Marks the proposals of [before] that the server dropped as stale: they are
  /// not in [after], and [gone] says why. [text] is the new text.
  void dropped(
    List<Proposal> before,
    List<Proposal> after,
    Map<int, String> gone,
    String text,
  ) {
    final there = {for (final proposal in after) proposal.id};
    final lost = [
      for (final proposal in before)
        if (!there.contains(proposal.id) && gone[proposal.id] == 'stale')
          proposal,
    ];
    if (lost.isEmpty) return;
    final splices = diffChars(_text, text);
    follow(text);
    for (final proposal in lost) {
      pulse(SignalKind.gone, _carry(proposal.span, splices));
    }
  }

  @override
  void dispose() {
    _closed = true;
    for (final timer in _timers) {
      timer.cancel();
    }
    super.dispose();
  }
}
