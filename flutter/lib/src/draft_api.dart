/// The calls to Draft Studio's server, over any [http.Client].
library;

import 'dart:convert';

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
  /// It waits as a proposal, or there was nothing to change.
  ok,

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

  /// The draft [id] as it is now.
  Future<DraftState> load(String id) async => _state(await _send('drafts/$id'));

  /// Every version of the draft, oldest first: `(version, text)`.
  Future<List<(int, String)>> versions(String id) async =>
      switch (await _send('drafts/$id/history')) {
        {'versions': final List<Object?> all} => [
          for (final item in all)
            if (item case {'v': final int version, 'text': final String text})
              (version, text),
        ],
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
        _ => Outcome.ok,
      };

  /// Takes the proposal, or only [text] of it.
  Future<DraftState> accept(String id, Proposal proposal, {String? text}) =>
      _resolve(id, proposal, 'accept', {'text': ?text});

  /// Drops the proposal.
  Future<DraftState> reject(String id, Proposal proposal) =>
      _resolve(id, proposal, 'reject', const {});

  Future<DraftState> _resolve(
    String id,
    Proposal proposal,
    String action,
    Json more,
  ) async => _state(
    await _send('drafts/$id/proposals/${proposal.id}/$action', {
      'rev': proposal.rev,
      ...more,
    }),
  );

  /// Marks [text] as fit to send, if it is still the text of the draft.
  Future<DraftState> approve(String id, String text) async =>
      _state(await _send('drafts/$id/approve', {'text': text}));

  /// Takes the approval back.
  Future<DraftState> unapprove(String id) async =>
      _state(await _send('drafts/$id/unapprove', const {}));

  /// Puts the approved mail in Gmail's drafts. Nothing here can send it.
  Future<void> toGmail(String id) => _send('drafts/$id/gmail', const {});

  DraftState _state(Object? json) {
    try {
      return DraftState.fromJson(json);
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
    final Object? json;
    try {
      json = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw const DraftApiException('bad-response');
    }
    if (response.statusCode < 300) return json;
    throw switch (json) {
      {'error': 'stale', 'state': final Object state} => StaleDraft(
        _state(state),
      ),
      {'error': final String code} => DraftApiException(code),
      _ => const DraftApiException('bad-response'),
    };
  }
}
