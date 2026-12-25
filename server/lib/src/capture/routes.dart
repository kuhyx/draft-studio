/// URL matching for the capture API.
library;

import 'dart:async';

import 'package:draft_studio_server/src/capture/service.dart';

// Matched undecoded, like the server: %2f never becomes a path separator.
final _capture = RegExp(r'^/api/drafts/([^/]+)/capture$');
final _request = RegExp(r'^/api/captures/([^/]+)/(grant|deny|shot)$');
final _denials = RegExp(r'^/api/drafts/([^/]+)/denials$');

/// The path of the open requests.
const pending = '/api/captures/pending';

/// True for every path this module answers (even with the wrong method).
bool matches(String path) =>
    path == pending ||
    _capture.hasMatch(path) ||
    _request.hasMatch(path) ||
    _denials.hasMatch(path);

/// (grant | deny, request id) when the call decides a permission request (both
/// re-run the capture).
(String, String)? decision(String method, String path) {
  final request = _request.firstMatch(path);
  if (method == 'POST' && request != null && request[2] != 'shot') {
    return (request[2]!, request[1]!);
  }
  return null;
}

/// (status, JSON body or PNG bytes); [body] reads the request JSON only when
/// needed.
Future<(int, Object)> handle(
  CaptureService service,
  String method,
  String path,
  FutureOr<Object?> Function() body,
) async {
  if (path == pending && method == 'GET') return service.listPending();
  if (_denials.firstMatch(path) case final denials?) {
    return switch (method) {
      'GET' => service.listDenials(denials[1]!),
      'POST' => service.clearDenials(denials[1]!, await body()),
      _ => notFound,
    };
  }
  final capture = _capture.firstMatch(path);
  if (capture != null && method == 'POST') {
    return await service.capture(capture[1]!, await body());
  }
  if (_request.firstMatch(path) case final request?) {
    final rid = request[1]!;
    switch ((request[2], method)) {
      case ('shot', 'GET'):
        return service.shot(rid);
      case ('grant', 'POST'):
        return await service.grant(rid, body: await body());
      case ('deny', 'POST'):
        return await service.deny(rid);
    }
  }
  return notFound;
}
