/// The draft on this device: what the server has, and what waits to go there.
library;

import 'dart:math';

import 'package:draft_studio/src/edits.dart';
import 'package:draft_studio/src/models.dart';
import 'package:draft_studio/src/phone_items.dart';
import 'package:draft_studio/src/phone_pending.dart';
import 'package:flutter/foundation.dart';

part 'working_patch.dart';
part 'working_phone.dart';

/// One place to go back to.
@immutable
class _Step {
  const new(this.body, this.shown, this.newest, this.lowest);

  final Tinted body;
  final List<Proposal> shown;

  /// The highest proposal number known then: a later one is no part of it.
  final int newest;

  /// The lowest local id of the phone known then: a lower one is later.
  final int lowest;

  /// Whether [proposal] came after this step.
  bool isBefore(int id) => id > 0 ? id > newest : id < lowest;
}

/// Proposals after [splices]; one that a change touches is gone.
List<Proposal> _moved(List<Proposal> all, List<Splice> splices) => [
  for (final proposal in all)
    if (carrySpan(proposal.span, splices) case final span?) proposal.at(span),
];

/// The text as the owner sees it. All of it works without a connection;
/// what he did goes out with the next [patch].
class WorkingCopy {
  /// Starts from the text that the app brought.
  new(DraftSeed seed)
    : _seed = seed,
      _body = Tinted(seed.text, normalize([(0, seed.text.length)])),
      to = seed.to,
      subject = seed.subject,
      lang = seed.lang;

  /// Goes on where [toJson] stopped; throws a [FormatException] on any other
  /// thing.
  factory fromJson(DraftSeed seed, Object? json) {
    if (json case {
      'server': final Object? server,
      'text': final String text,
      'claude': final List<Object?> claude,
      'to': final String to,
      'subject': final String subject,
      'revive': final List<Object?> revived,
      'drop': final List<Object?> dropped,
      'sent': final List<Object?> sent,
    }) {
      final copy = WorkingCopy(seed)
        .._server = server == null ? null : DraftState.fromJson(server)
        .._body = Tinted(text, readRanges(claude))
        ..to = to
        ..subject = subject
        ..lang = switch (json['lang']) {
          final String lang => lang,
          _ => seed.lang,
        }
        .._revived.addAll(Proposal.listFrom(revived))
        .._dropped.addAll(dropped.whereType())
        ..sent.addAll(sent.whereType())
        .._readPhone(json);
      return copy.._recount();
    }
    throw const FormatException('not a working copy');
  }

  /// How many steps back there are.
  static const maxSteps = 100;

  /// Typing that goes on within this time is one step.
  static const joinWithin = Duration(seconds: 1);

  final DraftSeed _seed;
  DraftState? _server;
  Tinted _body;

  /// The recipient of a mail.
  String to;

  /// The subject of a mail.
  String subject;

  /// Language tag of the text.
  String lang;
  List<Proposal> _shown = const [];
  int _newest = 0;
  int _lowest = 0;

  /// What the phone answered and the server does not have yet.
  final List<PhoneItem> phone = [];

  /// The start that the phone wrote and the server does not have yet.
  PhoneStart? start;

  /// Jobs that the PC may still do.
  final List<Begun> begun = [];

  /// What the phone is being asked.
  final List<Pending> pending = [];

  /// The number that the server gave a proposal of the phone, by its local id.
  final Map<int, int> numbers = {};
  DateTime? _typed;

  /// Proposals that an undo brought back and the server does not have yet.
  final List<Proposal> _revived = [];

  /// Proposals that are decided here and not on the server yet.
  final Set<int> _dropped = {};
  final List<_Step> _undo = [];
  final List<_Step> _redo = [];

  /// Texts on their way whose arrival nobody confirmed.
  final List<String> sent = [];

  /// The newest state of the server; null before the first answer.
  DraftState? get server => _server;

  /// The text, with Claude's stretches.
  Tinted get body => _body;

  /// The changes that wait for the owner, where they lie in [body].
  List<Proposal> get shown => _shown;

  /// Whether there is a step to take back.
  bool get canUndo => _undo.isNotEmpty;

  /// Whether there is a step to make again.
  bool get canRedo => _redo.isNotEmpty;

  /// Whether the server lacks something from here.
  bool get isDirty => switch (_server) {
    null => true,
    final server =>
      _revived.isNotEmpty ||
          _dropped.any((id) => id > 0) ||
          to != server.to ||
          subject != server.subject ||
          lang != server.lang ||
          _body.text != server.body.text ||
          !listEquals(_body.claude, server.body.claude),
  };

  /// Whether the owner approved exactly this.
  bool get isApproved => !isDirty && _server!.approved;

  /// The owner's typing made [text] of the body, at the time [at].
  void type(String text, DateTime at) {
    final splice = oneSplice(_body.text, text);
    if (splice == null) return;
    final last = _typed;
    if (last == null || at.difference(last) >= joinWithin) _mark();
    _typed = at;
    _redo.clear();
    _setBody(Tinted(text, carryRanges(_body.claude, [splice])));
  }

  /// Puts the older text [body] in place, as one step.
  void restore(Tinted body) {
    if (body.text == _body.text) return;
    _mark();
    _typed = null;
    _redo.clear();
    _setBody(body);
  }

  /// The changes inside [proposal], word by word, where they lie in [body].
  List<Splice> hunksOf(Proposal proposal) => [
    for (final Splice(:from, :to, :insert) in diffWords(
      _body.text.substring(proposal.from, proposal.to),
      proposal.replacement,
    ))
      Splice(proposal.from + from, proposal.from + to, insert),
  ];

  /// Makes the changes of [proposal], without those whose place in [hunksOf]
  /// is in [leftOut].
  void accept(Proposal proposal, {Set<int> leftOut = const {}}) {
    final taken = [
      for (final (index, hunk) in hunksOf(proposal).indexed)
        if (!leftOut.contains(index)) hunk,
    ];
    final shift = taken.fold(0, (sum, hunk) => sum + hunk.delta);
    final others = [
      for (final other in _shown)
        if (other.id != proposal.id)
          if (other.from >= proposal.to)
            other.at((other.from + shift, other.to + shift))
          else
            other,
    ];
    final claude = [...carryRanges(_body.claude, taken)];
    var moved = 0;
    for (final hunk in taken) {
      final from = hunk.from + moved;
      claude.add((from, from + hunk.insert.length));
      moved += hunk.delta;
    }
    _decide(
      proposal,
      Tinted(applySplices(_body.text, taken), normalize(claude)),
      others,
    );
  }

  /// Drops [proposal]; the text stays.
  void reject(Proposal proposal) => _decide(proposal, _body, [
    for (final other in _shown)
      if (other.id != proposal.id) other,
  ]);

  /// Drops all of [shown] in one step.
  void rejectAll() {
    if (_shown.isEmpty) return;
    _mark();
    _typed = null;
    _redo.clear();
    for (final proposal in _shown) {
      _drop(proposal.id);
    }
    _setBody(_body, keep: const []);
  }

  void _decide(Proposal proposal, Tinted body, List<Proposal> others) {
    _mark();
    _typed = null;
    _redo.clear();
    _drop(proposal.id);
    _setBody(body, keep: others);
  }

  /// Takes the last step back.
  void undo() => _go(_undo, _redo);

  /// Makes the step again that [undo] took back.
  void redo() => _go(_redo, _undo);

  void _go(List<_Step> from, List<_Step> to) {
    if (from.isEmpty) return;
    final step = from.removeLast();
    to.add(_here());
    final revs = {for (final old in step.shown) old.id: old.rev};
    // What Claude brought since then is no part of the step: it stays.
    final later = _moved([
      for (final now in _shown)
        if (step.isBefore(now.id) || now.rev > (revs[now.id] ?? now.rev)) now,
    ], diffChars(_body.text, step.body.text));
    _dropped.addAll([
      for (final now in _shown)
        if (!step.isBefore(now.id) && !revs.containsKey(now.id)) now.id,
    ]);
    _typed = null;
    _setBody(
      step.body,
      keep: [
        ...later,
        for (final old in step.shown)
          if ((old.id > 0 || _item(old.id) != null) &&
              later.every(
                (now) =>
                    now.id != old.id &&
                    !(now.from < old.to && old.from < now.to),
              ))
            old,
      ],
    );
    // A change of the phone that is back takes its place again.
    for (final proposal in _shown) {
      _dropped.removeAll(_item(proposal.id)?.revises ?? const []);
    }
    _recount();
  }

  _Step _here() => _Step(_body, _shown, _newest, _lowest);

  void _mark() {
    _undo.add(_here());
    if (_undo.length > maxSteps) _undo.removeAt(0);
  }

  /// Puts [body] in place. The proposals of [keep], placed in it, survive
  /// whatever the change touches; without it only the untouched ones do.
  void _setBody(Tinted body, {List<Proposal>? keep}) {
    final wanted = keep ?? _moved(_revived, diffChars(_body.text, body.text));
    _body = body;
    _revived.clear();
    _dropped.removeAll([for (final proposal in wanted) proposal.id]);
    _recount();
    final there = {for (final proposal in _shown) proposal.id};
    final hidden = _hidden();
    _revived.addAll(
      wanted.where(
        (proposal) =>
            proposal.id > 0 &&
            !there.contains(proposal.id) &&
            !hidden.contains(proposal.id),
      ),
    );
    _recount();
  }

  void _recount() {
    final server = _server;
    final own = {for (final proposal in _revived) proposal.id};
    final hidden = _hidden();
    final pending = [
      for (final proposal in server?.proposals ?? const <Proposal>[])
        if (!_dropped.contains(proposal.id) &&
            !own.contains(proposal.id) &&
            !hidden.contains(proposal.id))
          proposal,
    ];
    _shown = [
      ..._revived.where((proposal) => !hidden.contains(proposal.id)),
      ..._ofPhone(),
      if (server != null)
        ..._moved(pending, diffChars(server.body.text, _body.text)),
    ]..sort((a, b) => a.from.compareTo(b.from));
    _newest = _shown.fold(_newest, (most, proposal) => max(most, proposal.id));
    _lowest = phone.fold(_lowest, (least, item) => min(least, item.number));
  }

  /// All that the server lacks.
  DraftPatch patch() => DraftPatch._(
    _server!,
    _body,
    to,
    subject,
    lang,
    [..._revived],
    {..._dropped.where((id) => id > 0)},
  );

  /// The server took [patch] and answered [now].
  void landed(DraftPatch patch, DraftState now) {
    final revived = {for (final proposal in patch._revived) proposal.id};
    _revived.removeWhere((proposal) => revived.contains(proposal.id));
    _dropped.removeAll(patch._dropped);
    adopt(now, base: patch.body.text);
  }

  /// The server has [now]. What the owner did here stays on top of it. The
  /// text [base] is the last one that both sides knew, if it is not that of
  /// [server].
  void adopt(DraftState now, {String? base}) {
    final old = _server;
    final from = base ?? old?.body.text ?? _seed.text;
    if (old != null && old.id != now.id) {
      // The old one is in the trash: its proposals are not those of this one.
      for (final list in [_revived, _undo, _redo]) {
        list.clear();
      }
      _dropped.clear();
      _forgetPhone();
    }
    final next = merge(from, _body, now.body);
    if (now.body.text != from) {
      _rebase(_undo, from, now.body);
      _rebase(_redo, from, now.body);
    }
    if (now.version != old?.version) sent.clear();
    if (to == (old?.to ?? _seed.to)) to = now.to;
    if (subject == (old?.subject ?? _seed.subject)) subject = now.subject;
    if (lang == (old?.lang ?? _seed.lang)) lang = now.lang;
    _server = now;
    _setBody(next);
  }

  void _rebase(List<_Step> steps, String from, Tinted theirs) {
    for (final (index, step) in steps.indexed) {
      final body = merge(from, step.body, theirs);
      final splices = diffChars(step.body.text, body.text);
      steps[index] = _Step(
        body,
        _moved(step.shown, splices),
        step.newest,
        step.lowest,
      );
    }
  }

  /// Puts in place what [other], the copy of a tab that is gone, did on top of
  /// [base]. What this copy did stays under it.
  void replay(WorkingCopy other, {required String base}) {
    final was = other._server;
    final next = merge(base, other._body, _body);
    if (other.to != (was?.to ?? _seed.to)) to = other.to;
    if (other.subject != (was?.subject ?? _seed.subject)) {
      subject = other.subject;
    }
    if (other.lang != (was?.lang ?? _seed.lang)) lang = other.lang;
    _dropped.addAll(other._dropped.where((id) => id > 0));
    _mergePhone(other);
    sent.addAll(other.sent);
    final own = {for (final proposal in _revived) proposal.id};
    _setBody(
      next,
      keep: [
        ..._moved(_revived, diffChars(_body.text, next.text)),
        for (final proposal in _moved(
          other._revived,
          diffChars(other._body.text, next.text),
        ))
          if (!own.contains(proposal.id)) proposal,
      ],
    );
  }

  /// [adopt] of a restored version: one step, that [undo] takes back.
  void takeOver(DraftState now) {
    final before = _here();
    final steps = [..._undo];
    adopt(now);
    _typed = null;
    _redo.clear();
    _undo
      ..clear()
      ..addAll(steps)
      ..add(before);
  }

  /// Shows the saved text [body], older than what is here: not [undo] but
  /// [redo] goes back from it.
  void older(Tinted body) {
    _redo.add(_here());
    _typed = null;
    _setBody(body);
  }

  /// All but the steps, to go on after a restart of the app.
  Json toJson() => {
    'server': _server?.json,
    'text': _body.text,
    'claude': _pairs(_body.claude),
    'to': to,
    'subject': subject,
    'lang': lang,
    'revive': _revived,
    'drop': [..._dropped],
    'sent': sent,
    if (phone.isNotEmpty) 'phone': phone,
    'start': ?start,
    if (begun.isNotEmpty) 'begun': begun,
    if (pending.isNotEmpty) 'pending': pending,
  };
}
