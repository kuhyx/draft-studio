import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'page.dart';

/// The address the tests decide about.
const url = 'https://panel.example/api/orders/17/delete?confirm=yes&all=1';
const _png =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGA'
    'WjR9awAAAABJRU5ErkJggg==';

/// A refused press.
Map<String, Object?> press([String id = 'r1']) => {
  'id': id,
  'reason': 'submit',
  'detail': 'POST $url',
};

/// Refused writes.
Map<String, Object?> writes([String id = 'r2', List<Object?>? blocked]) => {
  'id': id,
  'reason': 'request',
  'detail': 'the page sends',
  'blocked':
      blocked ??
      [
        ['POST', '$url&n=1'],
        ['OPTIONS', '$url&n=2'],
        ['PUT', '$url&n=3'],
      ],
  'announces': ['', 'delete', ''],
};

/// One held answer.
Map<String, Object?> answer({
  String id = 'h1',
  List<Object?> requests = const [],
  List<Object?> login = const [],
  List<Object?> failed = const [],
  bool busy = false,
  int tries = 0,
  int? from,
  int? to,
}) => {
  'id': id,
  'requests': requests,
  'login': login,
  'busy': busy,
  'tries': tries,
  'failed': failed,
  'from': ?from,
  'to': ?to,
};

/// The server: [held] is what waits; [posts] each decision as path and body.
class HeldServer {
  new(this.held);

  List<Object?> held;
  String? refuse;
  Completer<void>? slow;

  /// Holds the picture back until it completes.
  Completer<void>? loading;
  final List<String> posts = [];
  List<Object?> history = [];

  late final PageServer server =
      PageServer({
          '/api/open': (_) => _draft(),
          '/api/drafts/a': (_) => _draft(),
          '/api/drafts/a/held': (request) => request.method == 'GET'
              ? {'held': held, 'released': <Object?>[]}
              : _decide(request),
          for (final id in ['r1', 'r2']) ...{
            '/api/captures/$id/grant': _decide,
            '/api/captures/$id/deny': _decide,
            '/api/captures/$id/shot': (_) =>
                http.Response.bytes(base64Decode(_png), 200),
          },
          '/api/drafts/a/held/h1/login': _decide,
          '/api/drafts/a/history': (_) => {'versions': history},
          '/api/drafts/a/restore': _decide,
        })
        ..hold = (path) => path.contains('captures') && path.endsWith('shot')
            ? loading?.future
            : (path.endsWith('grant') ||
                      path.endsWith('login') ||
                      path.endsWith('restore')
                  ? slow?.future
                  : null);

  Object? _decide(http.Request request) {
    posts.add('${request.url.path} ${request.body}');
    final code = refuse;
    if (code != null) {
      return http.Response(jsonEncode({'error': code}), 409);
    }
    return request.url.path.endsWith('restore')
        ? _draft(text: 'old words')
        : <String, Object?>{};
  }

  Map<String, Object?> _draft({String text = 'one two three'}) => {
    'meta': {
      'id': 'a',
      'kind': 'text',
      'version': 3,
      'to': '',
      'subject': '',
      'lang': '',
      'phase': 'editing',
      'brief': '',
      'intake': <Object?>[],
      'asks': <Object?>[],
    },
    'text': text,
    'claude': <Object?>[],
    'approved': false,
    'proposals': <Object?>[],
    'holds': [for (final one in held) (one! as Map)['id']],
  };
}
