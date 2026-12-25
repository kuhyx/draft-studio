/// One open draft: the copy on this device, and its talk with the server.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:draft_studio/src/draft_api.dart';
import 'package:draft_studio/src/edits.dart';
import 'package:draft_studio/src/held_answers.dart';
import 'package:draft_studio/src/models.dart';
import 'package:draft_studio/src/notice.dart';
import 'package:draft_studio/src/picture_refs.dart';
import 'package:draft_studio/src/working_copy.dart';
import 'package:flutter/foundation.dart';
import 'package:relay_http_flutter/relay_http_flutter.dart' show PcException;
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

/// Holds a draft open. Every edit counts at once and is kept on the device;
/// the server gets it a moment later, or when the connection is back.
class DraftSession extends ChangeNotifier {
  /// Opens the copy of [seed] on this device. [connect] adds the server.
  new({required this.seed, required this._prefs, this.clock = DateTime.now}) {
    _copy = _restore();
  }

  /// How long the owner must pause before his text goes out.
  static const saveDelay = Duration(milliseconds: 800);

  /// Which draft it is.
  final DraftSeed seed;

  /// The time now.
  final DateTime Function() clock;

  final SharedPreferences _prefs;
  late final WorkingCopy _copy;
  DraftApi? _api;
  DraftStatus _status = DraftStatus.local;
  final List<DraftJob> _jobs = [];
  final Map<String, Future<Uint8List?>> _pictures = {};
  Timer? _pause;
  bool _closed = false;

  /// Whether to look at the server's state before the next save.
  bool _unsure = true;
  Future<void> _queue = Future.value();
  Future<void>? _next;

  WorkingCopy _restore() {
    final kept = _prefs.getString(seed.place);
    if (kept == null) return WorkingCopy(seed);
    try {
      return WorkingCopy.fromJson(seed, jsonDecode(kept));
    } on FormatException {
      return WorkingCopy(seed);
    }
  }

  /// The text, with Claude's stretches.
  Tinted get body => _copy.body;

  /// The recipient of a mail.
  String get to => _copy.to;

  /// The subject of a mail.
  String get subject => _copy.subject;

  /// Language tag of the text; empty before anybody chose one.
  String get lang => _copy.lang;

  /// How far the draft is.
  DraftPhase get phase =>
      _copy.server?.phase ??
      (seed.id == null ? DraftPhase.written : DraftPhase.unknown);

  /// What the owner needs.
  String get brief => _copy.server?.brief ?? '';

  /// Claude's questions about the brief, oldest first.
  List<Question> get intake => _copy.server?.intake ?? const [];

  /// Claude's changes that wait for the owner.
  List<Proposal> get proposals => _copy.shown;

  /// The questions so far, oldest first.
  List<Ask> get asks => _copy.server?.asks ?? const [];

  /// Whether the owner approved exactly this text.
  bool get isApproved => _copy.isApproved;

  /// Whether there is a step to take back.
  bool get canUndo => _copy.canUndo;

  /// Whether there is a step to make again.
  bool get canRedo => _copy.canRedo;

  /// Where the text is.
  DraftStatus get status => _status;

  /// Claude's answers that wait for the owner.
  late final HeldAnswers held = HeldAnswers(this);

  /// What still runs.
  List<DraftJob> get jobs => List.unmodifiable(_jobs);

  /// The bytes of the picture [name]; null when the draft has no such one.
  /// Fails while the PC does not answer; the next call then tries again.
  Future<Uint8List?> picture(String name) =>
      _pictures[name] ??= Future.microtask(() => _fetch(name));

  Future<Uint8List?> _fetch(String name) async {
    final (api, server) = (_api, _copy.server);
    try {
      if (!isPictureName(name)) return null;
      if (api == null || server == null || _status == DraftStatus.offline) {
        throw const DraftApiException('offline');
      }
      return await api.picture(server.id, name);
    } on Exception catch (error) {
      if (error is DraftApiException && error.code == 'not-found') return null;
      unawaited(_pictures.remove(name));
      rethrow;
    }
  }

  /// Sends a picture to the PC and puts it on a line of its own, at the place
  /// that [caret] says when it is there.
  Future<DraftNotice?> addPicture(
    String name,
    Uint8List bytes, {
    required int Function() caret,
  }) async {
    if (bytes.length > maxPictureBytes) return DraftNotice.tooLarge;
    return await work(DraftJob.picture, (api, id) async {
      final stored = await api.addPicture(id, name, bytes);
      _pictures[stored] = Future.syncValue(bytes);
      type(withPicture(body.text, caret(), stored));
      return null;
    });
  }

  /// Sets the text as the owner typed it.
  void type(String text) => _edit((copy) => copy.type(text, clock()));

  /// Sets the recipient.
  void setTo(String to) => _edit((copy) => copy.to = to);

  /// Sets the subject.
  void setSubject(String subject) => _edit((copy) => copy.subject = subject);

  /// Sets the language.
  void setLang(String lang) => _edit((copy) => copy.lang = lang);

  /// The changes inside [proposal], word by word.
  List<Splice> hunksOf(Proposal proposal) => _copy.hunksOf(proposal);

  /// Makes the changes of [proposal] but for those at [leftOut].
  void accept(Proposal proposal, {Set<int> leftOut = const {}}) =>
      _edit((copy) => copy.accept(proposal, leftOut: leftOut));

  /// Drops [proposal].
  void reject(Proposal proposal) => _edit((copy) => copy.reject(proposal));

  /// Puts the older text [body] in place.
  void restore(Tinted body) => _edit((copy) => copy.restore(body));

  /// Takes the last step back.
  void undo() => _edit((copy) => copy.undo());

  /// Makes it again.
  void redo() => _edit((copy) => copy.redo());

  void _edit(void Function(WorkingCopy copy) change) {
    change(_copy);
    _keep();
    _saveSoon();
    notifyListeners();
  }

  void _saveSoon() {
    _pause?.cancel();
    if (_closed || _api == null || !_copy.isDirty) return;
    _pause = Timer(saveDelay, () => unawaited(_run()));
  }

  void _keep() {
    if (_closed) return;
    unawaited(_prefs.setString(seed.place, jsonEncode(_copy)));
  }

  /// Uses [api] from now on, and brings both sides together.
  Future<void> connect(DraftApi api) {
    _api = api;
    return sync();
  }

  /// Fetches what is new and sends what waits. Never throws: see [status].
  Future<void> sync() {
    _unsure = true;
    return _run();
  }

  /// One exchange after the other; the one that waits does the work of all
  /// that were asked for meanwhile.
  Future<void> _run() => _next ??= _inTurn(() {
    _next = null;
    return _exchange();
  });

  Future<T> _inTurn<T>(Future<T> Function() job) {
    final done = _queue.then((_) => job());
    _queue = done.then<void>((_) {}, onError: (_) {});
    return done;
  }

  Future<void> _exchange() async {
    final api = _api;
    if (api == null) return;
    _pause?.cancel();
    if (_copy.isDirty) _show(DraftStatus.saving);
    try {
      if (_unsure) {
        final now = await api.open(seed);
        await _adopt(api, now);
        unawaited(held.follow(api, now));
      }
      _unsure = false;
      // Who types on, or shares the draft with another device, gets a second
      // round; the rest waits for his next pause.
      for (var round = 0; round < 3 && _copy.isDirty; round++) {
        await _save(api);
      }
      _show(_copy.isDirty ? DraftStatus.saving : DraftStatus.saved);
      _saveSoon();
    } on DraftApiException {
      _unsure = true;
      _show(DraftStatus.refused);
    } on Exception {
      _unsure = true;
      _show(DraftStatus.offline);
    }
  }

  void _show(DraftStatus status) {
    _status = status;
    _tell();
  }

  void _tell() {
    if (!_closed) notifyListeners();
  }

  Future<void> _save(DraftApi api) async {
    final patch = _copy.patch();
    final text = patch.body.text;
    _copy.sent.add(text);
    _keep();
    try {
      _copy.landed(patch, await api.save(_copy.server!.id, patch.toJson()));
    } on StaleDraft catch (stale) {
      _copy.sent.remove(text);
      await _adopt(api, stale.state);
    } on PcException catch (error) {
      if (!error.mayHaveRun) _copy.sent.remove(text);
      rethrow;
    }
    _keep();
    _tell();
  }

  /// Takes [now] in. A save whose answer got lost may be part of it: then the
  /// owner's text grew from that one, and must not come in twice.
  Future<void> _adopt(DraftApi api, DraftState now) async {
    final sent = [..._copy.sent];
    final known = _copy.server?.version;
    String? base;
    if (sent.contains(now.body.text)) {
      base = now.body.text;
    } else if (sent.isNotEmpty && known != null && now.version != known) {
      for (final old in await api.versions(now.id)) {
        final text = old.body.text;
        if (old.number > known && sent.contains(text)) base = text;
      }
    }
    _copy.adopt(now, base: base);
    _keep();
    _tell();
  }

  /// What a request about [selection] is about. Without a selection it is the
  /// whole text. Claude's open changes there belong to it: he revises them.
  Target targetOf(Range? selection) {
    var (from, to) = selection ?? (0, body.text.length);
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
          : applySplices(body.text.substring(from, to), [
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

  /// Asks Claude [question] about [selection]. The answer comes in [asks].
  Future<DraftNotice?> ask(String question, {Range? selection}) {
    final text = body.text;
    final (from, to) = selection ?? (0, text.length);
    return work(DraftJob.ask, (api, id) async {
      await api.ask(id, {
        'text': text,
        'from': from,
        'to': to,
        'question': question,
      });
      await sync();
      return null;
    });
  }

  /// Asks Claude for other words for [selection], as [instruction] says. They
  /// come in [proposals].
  Future<DraftNotice?> rewrite(String instruction, {Range? selection}) {
    final text = body.text;
    final (:span, :previous, :revises) = targetOf(selection);
    return work(DraftJob.rewrite, (api, id) async {
      final outcome = await api.propose(id, {
        'text': text,
        'from': span.$1,
        'to': span.$2,
        'instruction': instruction,
        'previous': previous,
        'revises': revises,
      });
      await sync();
      return switch (outcome) {
        Outcome.proposed => null,
        Outcome.partial => DraftNotice.shotMissing,
        Outcome.unchanged => DraftNotice.unchanged,
        Outcome.dropped => DraftNotice.dropped,
        Outcome.held => DraftNotice.held,
      };
    });
  }

  /// Says what he needs. Claude asks back, or writes.
  Future<DraftNotice?> sendBrief(String words) =>
      _start((api, id) => api.brief(id, words));

  /// Answers Claude's open questions, in their order.
  Future<DraftNotice?> sendAnswers(List<String> answers) =>
      _start((api, id) => api.answer(id, answers));

  Future<DraftNotice?> _start(
    Future<Outcome> Function(DraftApi api, String id) send,
  ) => work(DraftJob.brief, (api, id) async {
    final outcome = await send(api, id);
    await sync();
    return switch (outcome) {
      Outcome.held => DraftNotice.held,
      Outcome.partial => DraftNotice.shotMissing,
      _ => null,
    };
  });

  /// Marks the text as fit to send, or takes that back.
  Future<DraftNotice?> setApproved({required bool approved}) {
    final text = body.text;
    return work(
      DraftJob.approve,
      (api, id) => _inTurn(() async {
        await _adopt(
          api,
          approved ? await api.approve(id, text) : await api.unapprove(id),
        );
        return null;
      }),
    );
  }

  /// Puts the approved mail in Gmail's drafts.
  Future<DraftNotice?> toGmail() => work(DraftJob.gmail, (api, id) async {
    await api.toGmail(id);
    return DraftNotice.inGmail;
  });

  /// Does [task] on the server once it has all that is here; answers what the
  /// owner should hear.
  Future<DraftNotice?> work(
    DraftJob job,
    Future<DraftNotice?> Function(DraftApi api, String id) task,
  ) async {
    _jobs.add(job);
    _tell();
    try {
      await _run();
      final api = _api;
      final server = _copy.server;
      if (api == null || server == null || _status == DraftStatus.offline) {
        return DraftNotice.offline;
      }
      return await task(api, server.id);
    } on DraftApiException catch (error) {
      return DraftNotice.fromCode(error.code);
    } on PcException catch (error) {
      return error.mayHaveRun ? DraftNotice.stillWorking : DraftNotice.offline;
    } on Exception {
      return DraftNotice.offline;
    } finally {
      _jobs.remove(job);
      _tell();
    }
  }

  /// Lets go of the draft. What still waits goes out all the same.
  @override
  void dispose() {
    _pause?.cancel();
    if (_api != null && _copy.server != null && _copy.isDirty) {
      _copy.sent.add(body.text);
      _keep();
      unawaited(_run());
    }
    _closed = true;
    held.dispose();
    super.dispose();
  }
}
