/// What a session keeps about a request while it is out.
part of 'draft_session.dart';

/// The requests of a [DraftSession] to the phone that a restart cut off.
extension SessionPending on DraftSession {
  /// Asks the phone again for what it was asked and has not answered here;
  /// completes with what the owner should hear.
  Future<List<DraftNotice>> resume() async {
    final writer = phone;
    if (writer == null) return const [];
    final notices = await Future.wait([
      for (final one in [..._copy.pending])
        if (!_running.contains(one.job)) _resumed(writer, one),
    ]);
    return [...notices.nonNulls];
  }

  Future<DraftNotice?> _resumed(PhoneWriter writer, Pending one) async {
    final job = switch (one.kind) {
      'ask' => DraftJob.ask,
      'rewrite' => DraftJob.rewrite,
      _ => DraftJob.brief,
    };
    _jobs.add(job);
    _tell();
    try {
      return await _onPhone(writer, one);
    } on PhoneClaudeException catch (error) {
      return DraftNotice.fromPhone(error.code);
    } on FormatException {
      return DraftNotice.phoneFailed;
    } finally {
      _jobs.remove(job);
      _tell();
    }
  }

  /// Changes the copy of this draft and keeps it. A closed session writes into
  /// what is stored now: a newer one may own that place.
  void _stored(void Function(WorkingCopy copy) change) {
    final copy = _closed ? _restore() : _copy;
    change(copy);
    unawaited(_copies.write(seed.place, jsonEncode(copy)));
  }

  void _unmark(Begun? mark) {
    if (mark == null) return;
    _stored(
      (copy) => copy.begun.removeWhere(
        (one) =>
            one.isSame(mark) &&
            one.at.millisecondsSinceEpoch == mark.at.millisecondsSinceEpoch,
      ),
    );
  }

  /// Takes what came of [one] in, once: not when another run of it did.
  DraftNotice? _finish(
    Pending one, [
    DraftNotice? Function(WorkingCopy copy)? change,
  ]) {
    DraftNotice? notice;
    _stored((copy) {
      final at = copy.pending.indexWhere((other) => other.job == one.job);
      if (at < 0) return;
      copy.pending.removeAt(at);
      notice = change?.call(copy);
    });
    if (!_closed) {
      _saveSoon();
      notifyListeners();
    }
    return notice;
  }
}
