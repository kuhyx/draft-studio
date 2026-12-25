/// Shared bits of the route bodies: the error type and request field checks.
library;

import 'package:draft_studio_server/src/claude.dart';
import 'package:draft_studio_server/src/json.dart';

/// Headers of an answer after which the connection ends.
const Map<String, String> closing = {'Connection': 'close'};

/// An error with an HTTP status and a short machine code (shown as an icon).
class ApiError implements Exception {
  /// Refuses with [status] and [code]; [extra] joins the body. [close] is for
  /// a request whose body was left unread, so the keep-alive connection must
  /// end.
  new(this.status, this.code, {bool close = false, Json? extra})
    : body = {'error': code, ...?extra},
      headers = close ? closing : const {};

  /// The HTTP status.
  final int status;

  /// The machine code.
  final String code;

  /// The JSON answer.
  final Json body;

  /// The extra headers of the answer.
  final Map<String, String> headers;

  @override
  String toString() => code;
}

/// The checked `text`, `from` and `to` of a request.
(String, int, int) span(Json body) {
  // Positions count UTF-16 units, like the editor.
  if ((body['text'], body['from'], body['to'])
      case (final String text, final int from, final int to)
      when 0 <= from && from <= to && to <= text.length) {
    return (text, from, to);
  }
  throw ApiError(400, 'bad-span');
}

/// What Claude is told about the draft in [state].
Context context(
  Json state, {
  String? text,
  (int, int)? sel,
  String instruction = '',
  String previous = '',
  List<String> assets = const [],
}) {
  final meta = state['meta']! as Json;
  return Context(
    kind: meta['kind']! as String,
    lang: meta['lang']! as String,
    brief: meta['brief']! as String,
    intake: [
      for (final item in (meta['intake']! as List).cast<Json>())
        if (item['a'] != null) item,
    ],
    text: text ?? state['text']! as String,
    subject: meta['subject']! as String,
    sel: sel,
    instruction: instruction,
    previous: previous,
    assets: assets,
  );
}
