/// The calls to Draft Studio's server, over any [http.Client].
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:draft_studio/src/models.dart';
import 'package:http/http.dart' as http;

/// The server refused; [code] is its short word for the reason.
class DraftApiException implements Exception {
  /// Creates the refusal.
  const new(this.code);

  /// Such as `not-found` or `claude`.
  final String code;

  @override
  String toString() => 'DraftApiException($code)';
}

/// The draft moved on since; [state] is how it is now.
class StaleDraft extends DraftApiException {
  /// Creates the refusal.
  const new(this.state) : super('stale');

  /// The newest state.
  final DraftState state;
}

/// Where Claude's answer to a rewrite went.
enum Outcome {
  /// It waits as a proposal.
  proposed,

  /// Claude would change nothing.
  unchanged,

  /// An edit came first.
  dropped,

  /// It waits for a permission.
  held,
}

/// Talks to the server. Uses only GET and POST: the phone's way to the PC
/// carries no other.
class DraftApi {
  /// Creates the client. The relay ignores the host of [base].
  new(this._http, {Uri? base})
    : _base = base ?? Uri.parse('http://127.0.0.1:8794');

  final http.Client _http;
  final Uri _base;

  /// The draft of [seed]: as it is, or made from it.
  Future<DraftState> open(DraftSeed seed) async =>
      _state(await _send('open', seed.toJson()));

  /// The drafts, newest first, as they came.
  Future<Object?> list() => _send('drafts');

  /// Starts a draft without a text.
  Future<DraftItem> create({required bool isMail}) async {
    final made = await _send('drafts', {'kind': isMail ? 'mail' : 'text'});
    return _read<DraftItem>(DraftItem.fromJson, made);
  }

  /// Puts the draft in the trash.
  Future<void> delete(String id) => _send('drafts/$id/delete', const {});

  /// Says what the owner needs. Whether the first text waits for a permission.
  Future<bool> brief(String id, String words) async =>
      _isHeld(await _send('drafts/$id/brief', {'brief': words}));

  /// Answers Claude's open questions, in their order. Whether the first text
  /// waits for a permission.
  Future<bool> answer(String id, List<String> answers) async =>
      _isHeld(await _send('drafts/$id/intake', {'answers': answers}));

  /// Every version of the draft, oldest first.
  Future<List<Version>> versions(String id) async =>
      switch (await _send('drafts/$id/history')) {
        {'versions': final List<Object?> all} => Version.listFrom(all),
        _ => throw const DraftApiException('bad-response'),
      };

  /// Saves [patch]; throws [StaleDraft] when its `base` is not the newest.
  Future<DraftState> save(String id, Json patch) async =>
      _state(await _send('drafts/$id/save', patch));

  /// Asks a question; the answer comes with the next state.
  Future<void> ask(String id, Json question) =>
      _send('drafts/$id/ask', question);

  /// Asks for other words; they come with the next state.
  Future<Outcome> propose(String id, Json request) async =>
      switch (await _send('drafts/$id/propose', request)) {
        {'held': _} => Outcome.held,
        {'outcome': 'stale' || 'gone' || 'overlap'} => Outcome.dropped,
        {'proposal': int()} => Outcome.proposed,
        _ => Outcome.unchanged,
      };

  /// Marks [text] as fit to send, if it is still the text of the draft.
  Future<DraftState> approve(String id, String text) async =>
      _state(await _send('drafts/$id/approve', {'text': text}));

  /// Takes the approval back.
  Future<DraftState> unapprove(String id) async =>
      _state(await _send('drafts/$id/unapprove', const {}));

  /// Puts the approved mail in Gmail's drafts. Nothing here can send it.
  Future<void> toGmail(String id) => _send('drafts/$id/gmail', const {});

  /// The bytes of the picture [name] of the draft.
  Future<Uint8List> picture(String id, String name) =>
      _bytes('drafts/$id/assets/$name');

  /// Adds a picture; answers the name that a text calls it by.
  Future<String> addPicture(String id, String name, Uint8List bytes) async =>
      switch (await _send('drafts/$id/assets', {
        'name': name,
        'data': base64Encode(bytes),
      })) {
        {'name': final String stored} => stored,
        _ => throw const DraftApiException('bad-response'),
      };

  bool _isHeld(Object? json) => json is Json && json['held'] != null;

  DraftState _state(Object? json) => _read(DraftState.fromJson, json);

  T _read<T>(T Function(Object? json) reader, Object? json) {
    try {
      return reader(json);
    } on FormatException {
      throw const DraftApiException('bad-response');
    }
  }

  /// POSTs [body], or GETs without one.
  Future<Object?> _send(String path, [Json? body]) async {
    final url = _base.resolve('/api/$path');
    final response = body == null
        ? await _http.get(url)
        : await _http.post(
            url,
            headers: const {'content-type': 'application/json'},
            body: jsonEncode(body),
          );
    if (response.statusCode >= 300) throw _refusal(response);
    return _decoded(response);
  }

  Future<Uint8List> _bytes(String path) async {
    final response = await _http.get(_base.resolve('/api/$path'));
    if (response.statusCode >= 300) throw _refusal(response);
    return response.bodyBytes;
  }

  Object? _decoded(http.Response response) {
    try {
      return jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw const DraftApiException('bad-response');
    }
  }

  DraftApiException _refusal(http.Response response) =>
      switch (_decoded(response)) {
        {'error': 'stale', 'state': final Object state} => StaleDraft(
          _state(state),
        ),
        {'error': final String code} => DraftApiException(code),
        _ => const DraftApiException('bad-response'),
      };
}
