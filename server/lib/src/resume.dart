/// What a new server takes up from the last one: its running jobs and its
/// login window.
library;

import 'dart:async';

import 'package:draft_studio_server/src/api.dart';
import 'package:draft_studio_server/src/capture/service.dart';
import 'package:draft_studio_server/src/heldjobs.dart' as heldjobs;
import 'package:draft_studio_server/src/heldsweep.dart' as heldsweep;
import 'package:draft_studio_server/src/jobapi.dart' as jobapi;
import 'package:draft_studio_server/src/jobs.dart';
import 'package:draft_studio_server/src/log.dart';
import 'package:draft_studio_server/src/loginwin.dart' as loginwin;

/// The server's side of a restart (`server.dart` is one).
abstract class Resumable {
  /// What the server is made of.
  Deps get deps;

  /// Takes screenshots.
  CaptureService get captures;

  /// The login windows.
  loginwin.LoginWindows get logins;

  Api _api() => Api(deps, captures);

  /// Takes up the jobs the last server left running; call once, before
  /// serving.
  List<Future<void>> resumeJobs() => deps.jobs?.resume(replay) ?? [];

  /// Runs one job again from its file.
  Future<Object?> replay(Job job) => jobapi.replay(_api(), job);

  /// Unsticks the held answers no replayed job owns (`heldsweep.dart`); call
  /// once, after [resumeJobs].
  List<Future<void>> resumeHeld() => [_sweep()];

  // After the current step, so the replayed jobs are there to own theirs.
  Future<void> _sweep() =>
      Future<void>.microtask(() => heldsweep.sweep(_api()))
          .catchError((Object e, StackTrace stack) {
            log.severe('held sweep failed', e, stack);
          });

  /// Adopts the login window the last server opened; call once, before
  /// serving.
  Future<void>? resumeLogin() =>
      logins.adopt()?.catchError((Object e, StackTrace stack) {
        log.severe('the login window was lost', e, stack);
      });

  /// The end of a login window: the hold's retry job (the same one its card's
  /// retry button runs).
  ///
  /// The job names the window; a restart in the middle replays that job, so a
  /// window whose retry job exists already is not retried again by the
  /// adopting server.
  Future<void> retryHeld(String draftId, String hold) async {
    final window = loginwin.read(deps.store.root);
    final jobs = deps.jobs;
    final unit = window?.unit ?? '';
    if (unit.isNotEmpty &&
        jobs != null &&
        jobs.find('retry', {'window': unit}) != null) {
      return;
    }
    await heldjobs.retry(_api(), draftId, hold, window: unit);
  }
}
