/// `POST .../held/<hid>/login {"origin"}`: opens the login window a hold waits
/// for.
library;

import 'dart:io';

import 'package:draft_studio_server/src/capture/service.dart';
import 'package:draft_studio_server/src/detach.dart';
import 'package:draft_studio_server/src/held.dart';
import 'package:draft_studio_server/src/heldapi.dart';
import 'package:draft_studio_server/src/log.dart';
import 'package:draft_studio_server/src/loginwin.dart';
import 'package:draft_studio_server/src/shots.dart';

/// Answers the login request of the hold [hid] (DraftNotFound for a bad draft
/// id
/// is the server's 404).
Future<Reply> handle(
  LoginWindows windows,
  Shots shots,
  String draftId,
  String hid,
  Object? body,
) async {
  final holds = HeldApi(shots).holds;
  final List<Object?> listed;
  try {
    listed = await holds.lock.run(() {
      final rec = holds.get(draftId, hid);
      return rec['status'] == held
          ? shots.heldView(rec)['login']! as List<Object?>
          : const <Object?>[];
    });
  } on HeldNotFound {
    return (404, {'error': 'not-found'});
  }
  final origin = body is Map ? body['origin'] : null;
  if (origin is! String || !listed.contains(origin)) {
    return (400, {'error': 'bad-origin'});
  }
  final bool started;
  try {
    started = await windows.start(draftId, hid, origin);
  } on IOException catch (e, trace) {
    return _failed(e, trace);
  } on DetachError catch (e, trace) {
    return _failed(e, trace);
  }
  return started ? (202, <String, Object?>{'started': true}) : busy;
}

Reply _failed(Object error, StackTrace trace) {
  log.severe('login window did not start', error, trace);
  return (502, <String, Object?>{'error': 'login-failed'});
}
