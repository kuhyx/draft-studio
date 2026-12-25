part of 'draft_session.dart';

/// What a session does with a part of Claude's changes.
extension DraftSessionHunks on DraftSession {
  /// Drops every open change in one step, so that one [DraftSession.undo]
  /// brings them all back (kuhy 2026-12-19).
  void rejectAll() => _edit((copy) => copy.rejectAll());

  /// Accepts or rejects only the changes of [proposal] whose place in
  /// [DraftSession.hunksOf] is in [hunks]; the others go on waiting.
  ///
  /// [DraftSession.accept] with `leftOut` drops what it leaves out. Only the
  /// server can keep it, so this needs the connection, unless [hunks] are all
  /// there are. When the proposal changed meanwhile nothing happens: what is
  /// left shows.
  Future<DraftNotice?> settle(
    Proposal proposal,
    Set<int> hunks, {
    required bool accept,
  }) async {
    final all = hunksOf(proposal);
    final Proposal(:id, :from, :to, :replacement) = proposal;
    if (hunks.length == all.length) {
      accept ? this.accept(proposal) : reject(proposal);
      return null;
    }
    final text = applySplices(body.text.substring(from, to), [
      for (final (index, hunk) in all.indexed)
        if (hunks.contains(index) == accept)
          Splice(hunk.from - from, hunk.to - from, hunk.insert),
    ]);
    return await work(
      DraftJob.load,
      (api, draft) => _inTurn(() async {
        final now = _copy.server!.proposals
            .where((one) => one.id == id && one.replacement == replacement)
            .firstOrNull;
        if (now == null) return null;
        try {
          final state = await api.settle(draft, now, text, accept: accept);
          await _adopt(api, state, takeOver: accept);
        } on StaleDraft catch (stale) {
          await _adopt(api, stale.state);
        }
        return null;
      }),
    );
  }
}
