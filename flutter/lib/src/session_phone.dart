/// What a session does without the PC, and how that gets there later.
part of 'draft_session.dart';

typedef _OnPhone = Future<DraftNotice?> Function(PhoneWriter writer);

/// How long a job that the PC may have begun is kept from the phone.
const begunFor = Duration(minutes: 15);

extension on DraftSession {
  DraftPhase _phonePhase(DraftPhase server) {
    final start = _copy.start;
    if (start == null ||
        (server != DraftPhase.brief && server != DraftPhase.intake)) {
      return server;
    }
    return start.text.isEmpty ? DraftPhase.intake : DraftPhase.written;
  }

  Begun _begunAt(
    String kind, [
    String text = '',
    int from = 0,
    int to = 0,
    String words = '',
  ]) => Begun(
    kind: kind,
    at: clock(),
    text: text,
    from: from,
    to: to,
    words: words,
  );

  void _forgetBegun() {
    final before = _copy.begun.length;
    _copy.begun.removeWhere((mark) => clock().difference(mark.at) > begunFor);
    if (_copy.begun.length != before) _keep();
  }

  /// The PC is unreachable and nothing went to it.
  Future<DraftNotice?> _without(
    DraftJob job,
    Begun? mark,
    _OnPhone? onPhone,
  ) async {
    final writer = phone;
    if (writer == null) return DraftNotice.offline;
    if (onPhone == null || mark == null) {
      return switch (job) {
        DraftJob.gmail ||
        DraftJob.load ||
        DraftJob.picture => DraftNotice.needsPc,
        _ => DraftNotice.offline,
      };
    }
    if (_copy.begun.any(mark.isSame)) return DraftNotice.pcMayHaveIt;
    try {
      return await onPhone(writer);
    } on PhoneClaudeException catch (error) {
      return DraftNotice.fromPhone(error.code);
    } on FormatException {
      return DraftNotice.phoneFailed;
    }
  }

  Context _context(
    String text, {
    (int, int)? span,
    String previous = '',
    String instruction = '',
    String? about,
    List<Json>? answered,
  }) => Context(
    kind: seed.isMail ? 'mail' : 'text',
    lang: lang,
    brief: about ?? brief,
    intake:
        answered ??
        [
          for (final question in intake)
            if (question.answer != null)
              {'q': question.text, 'a': question.answer},
        ],
    subject: subject,
    text: text,
    sel: span,
    previous: previous,
    instruction: instruction,
    assets: [...picturesIn(text)],
  );

  /// What [data] says besides its answer.
  DraftNotice? _noticeOf(Json data) =>
      data['needs_pc'] == true ? DraftNotice.needsPc : null;

  String _field(Json data, String name) => switch (data[name]) {
    final String value => value,
    _ => throw FormatException('$name is no text'),
  };

  /// Keeps [one] on the device, then asks the phone.
  Future<DraftNotice?> _onPhone(PhoneWriter writer, Pending one) async {
    _running.add(one.job);
    _stored((copy) {
      if (!copy.pending.any((other) => other.job == one.job)) {
        copy.pending.add(one);
      }
    });
    try {
      return await switch (one.kind) {
        'ask' => _phoneAsk(writer, one),
        'rewrite' => _phoneRewrite(writer, one),
        _ => _phoneStart(writer, one),
      };
    } on PhoneClaudeException {
      _finish(one);
      rethrow;
    } on FormatException {
      _finish(one);
      rethrow;
    } finally {
      _running.remove(one.job);
    }
  }

  Future<DraftNotice?> _phoneAsk(PhoneWriter writer, Pending one) async {
    final reply = await writer.run(
      writer.prompts.ask(_context(one.text, span: (one.from, one.to))),
      id: one.job,
    );
    final answer = _field(reply.data, 'answer');
    return _finish(one, (copy) {
      copy.take(
        PhoneItem.ask(
          job: reply.job,
          by: reply.by,
          text: one.text,
          from: one.from,
          to: one.to,
          words: one.words,
          answer: answer,
        ),
      );
      return _noticeOf(reply.data);
    });
  }

  Future<DraftNotice?> _phoneRewrite(PhoneWriter writer, Pending one) async {
    final Pending(:text, :words, :previous) = one;
    final reply = await writer.run(
      writer.prompts.rewrite(
        _context(
          text,
          span: (one.from, one.to),
          previous: previous,
          instruction: words,
        ),
      ),
      id: one.job,
    );
    final old = text.substring(one.from, one.to);
    final replacement = writer.prompts.clean(
      _field(reply.data, 'replacement'),
      owner: [text, previous, words, brief].join('\n'),
      baselines: [old, previous],
      instruction: words,
    );
    return _finish(one, (copy) {
      if (replacement == (previous.isEmpty ? old : previous)) {
        return _noticeOf(reply.data) ?? DraftNotice.unchanged;
      }
      final taken = copy.take(
        PhoneItem.proposal(
          job: reply.job,
          by: reply.by,
          text: text,
          from: one.from,
          to: one.to,
          words: words,
          answer: replacement,
          number: copy.nextNumber,
          previous: previous,
          revises: one.revises,
        ),
      );
      return taken ? _noticeOf(reply.data) : DraftNotice.dropped;
    });
  }

  /// Takes the next step of a start.
  Future<DraftNotice?> _phoneStart(PhoneWriter writer, Pending one) async {
    // Once it went out, the PC has it or may have it.
    if (_copy.start?.sent != null) {
      _finish(one);
      return DraftNotice.pcMayHaveIt;
    }
    final words = one.words;
    final answers = one.answers;
    var open = 0;
    final rounds = <Json>[
      if (one.kind == 'answers')
        for (final question in intake)
          {
            'q': question.text,
            'a':
                question.answer ??
                (open < answers.length ? answers[open++] : ''),
            'round': question.round,
          },
    ];
    final asked = {for (final item in rounds) item['round']}.length;
    var language = lang;
    Context context() => _context(one.text, about: words, answered: rounds);
    if (asked < maxIntakeRounds) {
      final reply = await writer.run(
        writer.prompts.intake(context()),
        id: one.job,
      );
      if (language.isEmpty) language = _field(reply.data, 'lang');
      final questions = switch (reply.data['questions']) {
        final List<Object?> list => list.whereType<String>().toList(),
        _ => throw const FormatException('questions are no list'),
      };
      if (questions.isNotEmpty) {
        return _finish(one, (copy) {
          copy
            ..start = PhoneStart(
              job: reply.job,
              by: reply.by,
              brief: words,
              intake: [
                ...rounds,
                for (final question in questions)
                  {'q': question, 'a': null, 'round': asked},
              ],
              lang: language,
            )
            ..lang = language;
          return null;
        });
      }
    }
    final reply = await writer.run(
      writer.prompts.draft(context()),
      id: one.next,
    );
    final text = writer.prompts.clean(
      _field(reply.data, 'text'),
      owner: [
        one.text,
        words,
        for (final round in rounds) round['a'],
      ].join('\n'),
    );
    final title = seed.isMail ? _field(reply.data, 'subject') : '';
    return _finish(one, (copy) {
      // A text that came in meanwhile is newer than what was written for none.
      if (copy.body.text != one.text) return DraftNotice.dropped;
      copy
        ..start = PhoneStart(
          job: reply.job,
          by: reply.by,
          brief: words,
          intake: rounds,
          lang: language,
          subject: title,
          text: text,
        )
        ..lang = language;
      if (copy.subject.isEmpty) copy.subject = title;
      _shownSaved = null;
      copy.restore(Tinted(text, [(0, text.length)]));
      return _noticeOf(reply.data);
    });
  }

  /// Gives the server the start that waits, before anything of [now] comes in
  /// here: two first texts must not grow into one. False when there is none,
  /// or this server takes none.
  Future<bool> _handStart(DraftApi api, DraftState now) async {
    var start = _copy.start;
    final known = _copy.server?.id;
    if (start == null || (known != null && known != now.id)) return false;
    final first = start.sent == null;
    final frozen = start.sent ?? (start.text.isEmpty ? '' : body.text);
    _copy.start = start = start.sending(frozen);
    _keep();
    final PhoneLanding landing;
    try {
      landing = await api.phone(now.id, {
        'job': start.job,
        'by': start.by.name,
        'kind': 'start',
        'brief': start.brief,
        'intake': start.intake,
        'lang': start.lang,
        'subject': start.subject,
        'text': frozen,
      });
    } on DraftApiException catch (error) {
      if (error.code != 'not-found') rethrow;
      _copy.start = start.sending(null);
      return false;
    } on PcException catch (error) {
      // It did not get there: the phone may still go on with it.
      if (first && !error.mayHaveRun) _copy.start = start.sending(null);
      _keep();
      rethrow;
    }
    final state = landing.state;
    if (state.body.text != frozen) {
      // The server kept its own: its subject and language count too.
      if (_copy.subject == start.subject) {
        _copy.subject = _copy.server?.subject ?? seed.subject;
      }
      if (_copy.lang == start.lang) {
        _copy.lang = _copy.server?.lang ?? seed.lang;
      }
    }
    _copy
      ..start = null
      ..adopt(state, base: frozen.isEmpty ? null : frozen);
    if (!landing.isIn) signals.pulse(SignalKind.gone, (0, body.text.length));
    _keep();
    _tell();
    return true;
  }

  /// Gives the server the answers and undecided changes of the phone.
  Future<void> _handOver(DraftApi api) async {
    for (final item in [..._copy.phone]) {
      if (!_copy.phone.contains(item)) continue;
      // What a landing or the owner changed meanwhile must be saved first.
      if (_copy.isDirty) break;
      // Taken or rejected on the device: it stays there, for undo.
      if (_copy.isDecided(item)) continue;
      var span = item.spanIn(body.text);
      if (item.isProposal && span == null) {
        _copy.handed(item);
        _keep();
        continue;
      }
      if (span == null) {
        final splices = diffChars(item.text, body.text);
        final from = mapPos(splices, item.from, after: false);
        span = (from, max(from, mapPos(splices, item.to, after: true)));
      }
      final PhoneLanding landing;
      try {
        landing = await api.phone(_copy.server!.id, {
          'job': item.job,
          'by': item.by.name,
          'kind': item.isProposal ? 'proposal' : 'ask',
          'text': body.text,
          'from': span.$1,
          'to': span.$2,
          if (item.isProposal) ...{
            'instruction': item.words,
            'previous': item.previous,
            'revises': _copy.stillThere(item),
            'replacement': item.answer,
          } else ...{
            'question': item.words,
            'answer': item.answer,
          },
        });
      } on DraftApiException catch (error) {
        // An older server: all of it waits for its update.
        if (error.code != 'not-found') rethrow;
        return;
      }
      _copy.handed(item, number: landing.proposal, now: landing.state);
      if (!landing.isIn) signals.pulse(SignalKind.gone, span);
      await _adopt(api, landing.state);
    }
    _tell();
  }
}
