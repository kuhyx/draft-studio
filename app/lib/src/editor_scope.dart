import 'dart:async';

import 'package:draft_studio/web.dart';
import 'package:draft_studio_app/src/desk.dart';
import 'package:draft_studio_app/src/status.dart';
import 'package:draft_studio_app/src/studio.dart';
import 'package:flutter/widgets.dart';

/// What every part of the editor gets: the open draft, the shared parts of
/// the page, and the ways to act on them. It tells its listeners about every
/// change of the draft, of what is held, and of the places marked for a while.
class Editor extends ChangeNotifier {
  /// Opens the editor on [desk].
  new({required this.desk, required this.studio}) {
    for (final part in _parts) {
      part.addListener(_changed);
    }
  }

  /// Keeps the draft in step.
  final Desk desk;

  /// The browser, the server and the words.
  final Studio studio;

  /// The status slot of the bar.
  final StatusLine status = StatusLine();

  /// The focus of the text field.
  final FocusNode textFocus = FocusNode();

  /// The held answer whose card is under the pointer: its place lights up.
  final ValueNotifier<String?> litHeld = ValueNotifier(null);

  int _running = 0;
  DraftStatus? _seen;
  StatusKind? _rested;

  /// The draft.
  DraftSession get session => desk.session;

  List<Listenable> get _parts => [
    session,
    session.held,
    session.signals,
    litHeld,
  ];

  /// Whether it is a mail; false before the server answered.
  bool get isMail => session.server?.kind == 'mail';

  /// Whether a call of [run] is under way.
  bool get isBusy => _running > 0;

  /// The error to show for [notice]; null for one that is no error, or that
  /// shows in the text.
  static String? codeOf(DraftNotice? notice) => switch (notice) {
    DraftNotice.claude => 'claude',
    DraftNotice.gmail => 'gmail',
    DraftNotice.notApproved => 'not-approved',
    DraftNotice.noRecipient => 'no-recipient',
    DraftNotice.missingAsset => 'missing-asset',
    DraftNotice.badImage => 'bad-image',
    DraftNotice.profileBusy => 'profile-busy',
    DraftNotice.tooLarge => 'too-large',
    DraftNotice.stale => 'stale',
    DraftNotice.offline => 'offline',
    DraftNotice.failed => 'server',
    _ => null,
  };

  /// Runs [work], a call of the session. The page is busy until the last one
  /// ends; an error goes to the status slot. Answers what the call answered.
  Future<DraftNotice?> run(Future<DraftNotice?> Function() work) async {
    _running++;
    _rested = null;
    status.value = PageStatus.busy;
    notifyListeners();
    DraftNotice? notice;
    try {
      notice = await work();
    } on Exception catch (error) {
      notice = DraftNotice.failed;
      _end(error is DraftApiException ? error.code : 'server');
      return notice;
    }
    final code = codeOf(notice);
    _end(code == null ? null : session.refusal ?? code);
    return notice;
  }

  void _end(String? code) {
    _running--;
    if (_closed) return;
    if (code != null) fail(code);
    _changed();
  }

  /// Shows the error [code] until the resting status changes.
  void fail(String code) {
    _rested = _resting.kind;
    status.fail(code);
  }

  /// Takes a step back; past this page's own steps, to older saved texts.
  void undo() =>
      session.canUndo ? session.undo() : unawaited(run(session.undoSaved));

  /// Makes the step again.
  void redo() => session.redo();

  /// Busy while an answer is held. One whose screenshots failed waits for the
  /// owner, not for the server: no spinner.
  PageStatus get _resting =>
      session.held.list.any((answer) => answer.failed.isEmpty)
      ? PageStatus.busy
      : session.isDirty
      ? PageStatus.unsaved
      : PageStatus.saved;

  void _changed() {
    final now = session.status;
    final lost = now == DraftStatus.offline || now == DraftStatus.refused;
    // The desk tries again every few seconds: say it once, not each time.
    if (lost && _seen != now) fail(session.refusal ?? 'offline');
    // It answers again: the error of the outage has had its time.
    final wasLost =
        _seen == DraftStatus.offline || _seen == DraftStatus.refused;
    if (now == DraftStatus.saved && wasLost) _rested = null;
    if (now != DraftStatus.saving) _seen = now;
    // While it only tries again, the outage goes on and so does its error.
    final isOut = lost || (wasLost && now == DraftStatus.saving);
    final resting = _resting;
    if (!isBusy && !isOut && resting.kind != _rested) {
      _rested = resting.kind;
      status.value = resting;
    }
    notifyListeners();
  }

  bool _closed = false;

  /// Lets go of the draft; what waits is still saved.
  @override
  void dispose() {
    _closed = true;
    for (final part in _parts) {
      part.removeListener(_changed);
    }
    status.dispose();
    textFocus.dispose();
    litHeld.dispose();
    unawaited(desk.close());
    super.dispose();
  }
}
