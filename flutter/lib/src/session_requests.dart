/// What the owner asks Claude for, or lets leave.
part of 'draft_session.dart';

/// The requests of a [DraftSession].
extension SessionRequests on DraftSession {
  /// What a request about [selection] is about.
  Target targetOf(Range? selection) =>
      targetIn(body.text, proposals, selection);

  /// Asks Claude [question] about [selection]. The answer comes in [asks].
  Future<DraftNotice?> ask(String question, {Range? selection}) {
    final text = body.text;
    final (from, to) = selection ?? (0, text.length);
    return signals.watch((from, to), text, (at) {
      return work(
        DraftJob.ask,
        (api, id) async {
          await api.ask(id, {
            'text': text,
            'from': from,
            'to': to,
            'question': question,
          });
          await sync();
          return null;
        },
        mark: _begunAt('ask', text, from, to, question),
        onPhone: (writer) => _onPhone(
          writer,
          Pending(
            kind: 'ask',
            job: phoneUlid(),
            text: text,
            from: from,
            to: to,
            words: question,
          ),
        ),
      );
    });
  }

  /// Asks Claude for other words for [selection], as [instruction] says. They
  /// come in [proposals].
  Future<DraftNotice?> rewrite(String instruction, {Range? selection}) {
    final text = body.text;
    final (:span, :previous, :revises) = targetOf(selection);
    return signals.watch(span, text, (at) {
      return work(
        DraftJob.rewrite,
        mark: _begunAt('rewrite', text, span.$1, span.$2, instruction),
        onPhone: (writer) => _onPhone(
          writer,
          Pending(
            kind: 'rewrite',
            job: phoneUlid(),
            text: text,
            from: span.$1,
            to: span.$2,
            words: instruction,
            previous: previous,
            revises: revises,
          ),
        ),
        (api, id) async {
          final (outcome, signal) = await api.proposeMarked(id, {
            'text': text,
            'from': span.$1,
            'to': span.$2,
            'instruction': instruction,
            'previous': previous,
            // What the phone proposed has its server number by now, if any.
            'revises': [
              for (final id in revises) ?(id > 0 ? id : _copy.numbers[id]),
            ],
          });
          await sync();
          if (signal != null) signals.pulse(signal, at.span);
          return switch (outcome) {
            Outcome.proposed => null,
            Outcome.partial => DraftNotice.shotMissing,
            Outcome.unchanged => DraftNotice.unchanged,
            Outcome.dropped => DraftNotice.dropped,
            Outcome.held => DraftNotice.held,
          };
        },
      );
    });
  }

  /// Says what he needs. Claude asks back, or writes.
  Future<DraftNotice?> sendBrief(String words) => _start(
    (api, id) => api.brief(id, words),
    mark: _begunAt('brief'),
    onPhone: (writer) => _startOnPhone(writer, 'brief', words),
  );

  /// Answers Claude's open questions, in their order.
  Future<DraftNotice?> sendAnswers(List<String> answers) => _start(
    (api, id) => api.answer(id, answers),
    mark: _begunAt('answers'),
    onPhone: (writer) => _startOnPhone(writer, 'answers', brief, answers),
  );

  Future<DraftNotice?> _startOnPhone(
    PhoneWriter writer,
    String kind,
    String words, [
    List<String> answers = const [],
  ]) => _onPhone(
    writer,
    Pending(
      kind: kind,
      job: phoneUlid(),
      next: phoneUlid(),
      text: body.text,
      words: words,
      answers: answers,
    ),
  );

  Future<DraftNotice?> _start(
    Future<Outcome> Function(DraftApi api, String id) send, {
    required Begun mark,
    required _OnPhone onPhone,
  }) => work(DraftJob.brief, mark: mark, onPhone: onPhone, (api, id) async {
    final outcome = await send(api, id);
    await sync();
    // The first text lost a picture: all of it says so.
    if (outcome == Outcome.partial) {
      signals.pulse(SignalKind.stripped, (0, body.text.length));
    }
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
}
