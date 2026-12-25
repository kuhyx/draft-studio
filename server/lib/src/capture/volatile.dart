/// Per-run tokens in a request URL, which a grant or a denial does not compare
/// (kuhy, 2026-12-04).
///
/// Google's batchexecute writes carry a session id and a request counter in the
/// query that change on every page load, so a granted re-run missed its grant
/// and asked again, for ever. [shape] masks only the values of the query keys
/// in
/// [volatileKeys]; the method, origin, path, every other key and value and the
/// order all still have to match, and a key's presence is compared too. The
/// guard still refuses everything nothing granted.
library;

import 'package:draft_studio_server/src/capture/urls.dart';
import 'package:draft_studio_server/src/errors.dart';

/// A request: its method and URL.
typedef Request = (String method, String url);

/// Google's per-load session id, its per-request counter and its cache-buster.
const volatileKeys = {'f.sid', '_reqid', 'zx'};

/// [text] unquoted and quoted again; as it stands where its escapes are not
/// UTF-8, so that two different URLs never get one shape.
String _requote(String text) {
  final plain = unquotePlusStrict(text);
  // A lone surrogate has no UTF-8 form either.
  if (plain == null || plain.runes.any((r) => r >= 0xd800 && r < 0xe000)) {
    return text;
  }
  return quotePlus(plain, safe: '*');
}

/// [request] with the value of every volatile query key masked as "*". A URL
/// that does not parse stays as it is.
Request shape(Request request) {
  final (method, url) = request;
  final SplitUrl parts;
  try {
    parts = urlsplit(url);
  } on ValueError {
    return request;
  }
  final pieces = splitQuery(parts.query);
  bool masked(String name) => volatileKeys.contains(unquotePlusStrict(name));
  if (!pieces.any((piece) => masked(piece.$1))) return request;
  final query = [
    for (final (name, value) in pieces)
      '${_requote(name)}=${masked(name) ? '*' : _requote(value)}',
  ].join('&');
  return (
    method,
    urlunsplit((
      scheme: parts.scheme,
      netloc: parts.netloc,
      path: parts.path,
      query: query,
      fragment: parts.fragment,
    )),
  );
}

/// Whether [a] and [b] are one request but for their per-run tokens.
bool same(Request a, Request b) => a == b || shape(a) == shape(b);
