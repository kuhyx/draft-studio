/// Screenshots draft studio's own Claude asks for, taken before kuhy sees the
/// answer.
///
/// kuhy (2026-11-27): "the draft logic itself should take those screenshots";
/// "fake images are worse than no image at all". A first draft or a proposal
/// arrives with `captures` and one marker line per key. Each capture runs
/// through the capture service first:
///
/// - 200: the marker becomes `![alt](assets/<asset>)`, a real stored file;
/// - 422 no-target / ambiguous-target: Claude is asked again with the error and
///   its `seen` labels, at most [maxFixes] times, then the line is dropped;
/// - 409 needs-permission / login-required / profile-busy: the whole answer is
///   held (`held.dart`) until each capture resolves (`heldapi.dart`);
/// - anything else, or a URL not written in kuhy's text: the line is dropped.
///
/// Every drop is recorded (`dropped`, and the draft's history); `stripInvented`
/// stays the last gate on the released text (`shotout.dart`). A proposal whose
/// every screenshot was dropped is held as failed, never released as a
/// text-only replacement; some dropped: it lands marked partial.
library;

import 'dart:collection';

import 'package:draft_studio_server/src/capture/service.dart';
import 'package:draft_studio_server/src/claude.dart';
import 'package:draft_studio_server/src/held.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/log.dart';
import 'package:draft_studio_server/src/shotout.dart' as shotout;
import 'package:draft_studio_server/src/shotreq.dart';
import 'package:draft_studio_server/src/store.dart';
import 'package:draft_studio_server/src/walks.dart';

/// How often Claude may correct one capture.
const maxFixes = 2;

/// A capture of Claude's queues behind a running one rather than fail as
/// profile-busy.
const queueWait = Duration(seconds: 120);

/// The errors a corrected capture can cure.
const fixable = ['no-target', 'ambiguous-target'];

/// An answer waiting for its screenshots, `{"held": <view>}`: the server
/// answers it with 202.
final class Held extends MapView<String, Object?> {
  /// The answer held as [view].
  new(Json view) : super({'held': view});
}

/// A shot that did not run yet.
Json newSlot(Json shot) => {
  'state': 'new',
  'rid': null,
  'origin': null,
  'md': null,
  'reason': null,
  'fixes': 0,
  'shot': shot,
};

/// The slot gets no image; a shot already taken (a failed walk's earlier shots)
/// stays taken.
void dropSlot(Json slot, String reason) {
  if (slot['state'] == 'done') return;
  slot.addAll({
    'state': 'dropped',
    'reason': reason,
    'rid': null,
    'origin': null,
  });
}

/// A run that did not finish: the slot waits on kuhy or the profile, or goes.
void _waitOrDrop(Json slot, String code, Json body) {
  switch (code) {
    case 'needs-permission':
      slot['state'] = 'pending';
      slot['rid'] = (body['request']! as Map)['id'];
    case 'login-required':
      slot.addAll({'state': 'login', 'origin': body['origin'], 'rid': null});
    case 'profile-busy':
      slot.addAll({'state': 'busy', 'rid': null});
    default:
      dropSlot(slot, code.isEmpty ? 'capture' : code);
  }
}

/// Runs one answer's captures; shared code for the fresh path and the held one.
///
/// The unit of a run is [unit]: a standalone capture, or every capture of its
/// walk.
class Shots {
  /// The pipeline of one server; [context] is what Claude is told about a
  /// record's draft.
  new(this.store, this.claude, this.captures, this.context)
    : held = HeldStore(store);

  /// The drafts.
  final Store store;

  /// Asked to correct a capture.
  final Claude claude;

  /// Takes the screenshots.
  final CaptureService captures;

  /// The context of a Claude call about a record.
  final Context Function(Json rec) context;

  /// The answers that wait.
  final HeldStore held;

  Shot _shot(Json rec, String key) =>
      parseShot(slotsOf(rec)[key]!['shot'], key: key);

  /// Records one run's result in every slot of [key]'s unit; true when a
  /// corrected run should go.
  ///
  /// A failed walk's reply holds the shots taken before its failing step
  /// (`shots`): they are kept (kuhy, 2026-11-27: the login-page shot was failed
  /// with the click after it), and so is a shot an earlier run of the walk
  /// took;
  /// only the slots still without an image move on the error.
  Future<bool> settle(Json rec, String key, int status, Json body) async {
    final keys = unit(rec, key);
    final all = slotsOf(rec);
    final code = '${body['error'] ?? ''}';
    final assets = <Object?, Object?>{
      if (status == 200 && !body.containsKey('shots'))
        key: body['asset']
      else
        for (final shot in (body['shots'] as List? ?? []).cast<Json>())
          shot['name']: shot['asset'],
    };
    for (final k in keys) {
      if (assets[k] case final String asset) {
        final slot = all[k]!;
        // rid stays on a failed walk's kept shot: the fix run `follows` it
        // (capture/reuse.dart).
        slot.addAll({
          'state': 'done',
          'md': imageMd((slot['shot']! as Map)['alt']! as String, asset),
          'rid': status == 200 ? null : slot['rid'],
          'origin': null,
        });
      }
    }
    final slots = [
      for (final k in keys)
        if (all[k]!['state'] != 'done') all[k]!,
    ];
    if (status == 200 || slots.isEmpty) {
      // A walk that ended early (a denied click): no image, never a stand-in.
      for (final slot in slots) {
        dropSlot(slot, 'not-shot');
      }
    } else if (fixable.contains(code) &&
        (all[keys.first]!['fixes']! as int) < maxFixes) {
      for (final k in keys) {
        all[k]!['fixes'] = (all[k]!['fixes']! as int) + 1;
      }
      return await _fix(rec, keys, body);
    } else {
      for (final slot in slots) {
        _waitOrDrop(slot, code, body);
      }
    }
    return false;
  }

  /// Asks Claude to correct the one capture the error belongs to ([locate]).
  Future<bool> _fix(Json rec, List<String> keys, Json error) async {
    var shots = [for (final k in keys) _shot(rec, k)];
    final (key, local) = locate(shots, error);
    final all = slotsOf(rec);
    final slot = all[key]!;
    final asked = (slot['shot']! as Map).cast<String, Object?>();
    try {
      final raw = await claude.fixCapture(context(rec), asked, local);
      slot['shot'] = parseShot(
        raw,
        key: key,
      ).copyWith(walk: asked['walk'] as String? ?? '').toJson();
      // The fixed capture wins over its neighbours in the walk ([align]).
      shots = [for (final k in keys) _shot(rec, k)];
      final aligned = align(shots, prefer: key);
      for (var i = 0; i < shots.length; i++) {
        if (aligned[i] != shots[i]) {
          all[aligned[i].key]!['shot'] = aligned[i].toJson();
        }
      }
    } on Exception catch (e) {
      if (e is! ClaudeError && e is! ShotError) rethrow;
      log.warning('capture $key: no fix from claude: $e');
      _drop(rec, keys, '${error['error']}');
      return false;
    }
    return true;
  }

  /// Captures [key]'s unit in one run, with Claude's corrections, until it
  /// settles.
  Future<void> run(Json rec, String key) async {
    while (true) {
      final keys = unit(rec, key);
      final List<Shot> shots;
      final Json spec;
      try {
        shots = [for (final k in keys) _shot(rec, k)];
        spec = specOf(shots);
      } on ShotError catch (e) {
        return _drop(rec, keys, e.code);
      }
      final kuhy = rec['sources']! as String;
      final bad = [
        for (final s in shots)
          for (final u in s.urls())
            if (!allowedUrl(u, kuhy)) u,
      ];
      if (bad.isNotEmpty) {
        log.warning("capture $key: url not in kuhy's text: $bad");
        return _drop(rec, keys, 'url');
      }
      // A fix run names a request of its walk: it reuses the walk's grants
      // (capture/reuse.dart).
      final follows = [
        for (final k in keys)
          if (slotsOf(rec)[k]!['rid'] case final String rid when rid.isNotEmpty)
            rid,
      ].firstOrNull;
      final (status, body) = await captures.capture(
        rec['draftId']! as String,
        spec,
        wait: queueWait,
        follows: follows,
      );
      if (!await settle(rec, key, status, body)) return;
    }
  }

  static void _drop(Json rec, List<String> keys, String reason) {
    for (final k in keys) {
      dropSlot(slotsOf(rec)[k]!, reason);
    }
  }

  /// Runs the answer's captures; the released result, or a [Held] view (saved
  /// for later).
  ///
  /// A replayed job (`rec["job"]`, `jobs.dart`) whose answer is already held
  /// gets that one, not another.
  Future<Json> answer(Json rec, List<Object?> asked) async {
    if (rec['job'] case final String job when job.isNotEmpty) {
      final known = held.byJob(rec['draftId']! as String, job);
      if (known != null && known['status'] == _heldStatus) {
        return Held(heldView(known));
      }
    }
    final answer = (rec['answer']! as Map).cast<String, Object?>();
    final (text, stripped) = shotout.strip(
      store,
      rec,
      answer['text']! as String,
    );
    answer['text'] = text;
    rec['stripped'] = stripped;
    final (shots, walks, dropped) = plan(asked, markers(text));
    rec['walks'] = walks;
    rec['dropped'] = dropped;
    final slots = <String, Json>{
      for (final MapEntry(:key, value: shot) in shots.entries)
        key: newSlot(shot.toJson()),
    };
    rec['shots'] = slots;
    for (final MapEntry(:key, value: slot) in slots.entries) {
      // A walk's first capture already ran the rest.
      if (slot['state'] == 'new') await run(rec, key);
    }
    if (holds(rec)) return Held(heldView(held.create(rec)));
    return release(rec);
  }

  static const _heldStatus = 'held';

  /// Some capture still waits on kuhy (permission, login) or on the profile.
  static bool isWaiting(Json rec) =>
      slotsOf(rec).values.any((s) => waiting.contains(s['state']));

  /// The answer is kept back: it waits on a capture, or none of its
  /// screenshots could be taken.
  bool holds(Json rec) => isWaiting(rec) || shotout.failed(rec);

  /// What the client sees of a held answer (`shotout.dart`).
  Json heldView(Json rec) => shotout.heldView(
    captures.pending,
    rec,
    store.get(rec['draftId']! as String)['text']! as String,
  );

  /// The released answer (`shotout.dart`).
  Json release(Json rec) => shotout.release(store, held, rec);
}
