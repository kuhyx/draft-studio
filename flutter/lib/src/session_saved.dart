part of 'draft_session.dart';

/// What a session does with copies and versions saved earlier.
extension DraftSessionSaved on DraftSession {
  /// Who wrote [DraftSession.to]: `you`, `claude`, or empty when not known.
  String get toAuthor => switch (_copy.server) {
    final server? when server.to == to => server.toAuthor,
    _ => 'you',
  };

  /// Who wrote [DraftSession.subject], like [toAuthor].
  String get subjectAuthor => switch (_copy.server) {
    final server? when server.subject == subject => server.subjectAuthor,
    _ => 'you',
  };

  /// Takes over the [copies] that tabs now gone had kept, oldest first; each
  /// goes on top of what is here. A broken one is left out. When it completes,
  /// all of it is in this session's own copy.
  Future<void> absorb(List<String> copies) => _inTurn(() async {
    for (final kept in copies) {
      try {
        await _replay(WorkingCopy.fromJson(seed, jsonDecode(kept)));
      } on FormatException {
        // Nothing to save there.
      }
    }
    _keep();
    _saveSoon();
    _tell();
  });

  Future<void> _replay(WorkingCopy other) async {
    final was = other.server;
    var here = _copy.server;
    if (was != null) {
      // The old draft is in the trash, so is what was typed in it.
      if (here != null && here.id != was.id) return;
      if (here == null || was.version > here.version) {
        _copy.adopt(was);
        here = was;
      }
    }
    var base = was?.body.text ?? seed.text;
    // A save under way when the tab died may have landed: then only what was
    // typed after it is new.
    final sent = other.sent;
    if (sent.contains(_copy.server?.body.text)) {
      base = _copy.server!.body.text;
    } else if (sent.isNotEmpty &&
        was != null &&
        here!.version > was.version &&
        _api != null) {
      try {
        for (final old in await _api!.versions(here.id)) {
          final text = old.body.text;
          if (old.number > was.version && sent.contains(text)) base = text;
        }
      } on Exception {
        // Without the history the saved text is the best that is known.
      }
    }
    _copy.replay(other, base: base);
  }

  /// Brings back version [number] on the server; [DraftSession.undo] takes it
  /// back.
  Future<DraftNotice?> restoreVersion(int number) => work(
    DraftJob.load,
    (api, id) => _inTurn(() async {
      _shownSaved = null;
      await _adopt(api, await api.restore(id, number), takeOver: true);
      _saveSoon();
      return null;
    }),
  );

  /// Undo past what this session did: shows the newest saved text that is
  /// older and differs. [DraftSession.redo] comes back.
  Future<DraftNotice?> undoSaved() => work(DraftJob.load, (api, id) async {
    final below = _shownSaved ?? _copy.server!.version + 1;
    for (final version in (await api.versions(id)).reversed) {
      if (version.number < below && version.body.text != body.text) {
        _edit((copy) => copy.older(version.body));
        _shownSaved = version.number;
        break;
      }
    }
    return null;
  });

  /// Takes in what the server has. When that fails, an edit still goes out:
  /// its save names the version it grew from, so the server refuses a stale
  /// one and answers with what it has.
  Future<void> _look(DraftApi api) async {
    // First: a [sync] asked for meanwhile looks again.
    _unsure = false;
    try {
      final now = await api.open(seed);
      if (!await _handStart(api, now)) await _adopt(api, now);
      unawaited(held.follow(api, now));
    } on Exception {
      _unsure = true;
      // A start that did not get there must not go out as a save.
      if (_copy.server == null || !_copy.isDirty || _copy.start != null) {
        rethrow;
      }
    }
  }
}
