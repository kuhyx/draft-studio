/// The calls to Draft Studio's server, over any [http.Client].
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:draft_studio/src/held.dart';
import 'package:draft_studio/src/history.dart';
import 'package:draft_studio/src/models.dart';
import 'package:draft_studio/src/signals.dart';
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

/// Talks to the server. Uses only GET and POST: the phone's way to the PC
/// Where the server put what the phone wrote.
typedef PhoneLanding = ({bool isIn, int? proposal, DraftState state});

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
  Future<DraftState> get(String id) async => _state(await _send('drafts/$id'));

  /// Brings back version [number] as a new version.
  Future<DraftState> restore(String id, int number) async =>
      _state(await _send('drafts/$id/restore', {'v': number}));

  /// The drafts, newest first, as they came.
  Future<Object?> list() => _send('drafts');

  /// Starts a draft without a text.
  Future<DraftItem> create({required bool isMail}) async {
    final made = await _send('drafts', {'kind': isMail ? 'mail' : 'text'});
    return _read<DraftItem>(DraftItem.fromJson, made);
  }

  /// Gives the server what the phone wrote; the same `job` lands once.
  Future<PhoneLanding> phone(String id, Json body) async {
    final answer = await _send('drafts/$id/phone', body);
    if (answer case {
      'outcome': final String outcome,
      'proposal': final Object? proposal,
      'state': final Object? state,
    }) {
      return (
        isIn: outcome == 'ok' || outcome == 'known',
        proposal: proposal is int ? proposal : null,
        state: _state(state),
      );
    }
    throw const DraftApiException('bad-answer');
  }

  /// Puts the draft in the trash.
  Future<void> delete(String id) => _send('drafts/$id/delete', const {});

  /// Says what the owner needs. Claude asks back, or writes the first text.
  Future<Outcome> brief(String id, String words) async =>
      Outcome.of(await _send('drafts/$id/brief', {'brief': words}));

  /// Answers Claude's open questions, in their order. He asks more, or
  /// writes the first text.
  Future<Outcome> answer(String id, List<String> answers) async =>
      Outcome.of(await _send('drafts/$id/intake', {'answers': answers}));

  /// Every version of the draft, oldest first.
  Future<List<Version>> versions(String id) async =>
      Version.listFrom(await _history(id));

  /// Every version and event of the draft, oldest first.
  Future<List<HistoryEntry>> history(String id) async =>
      HistoryEntry.listFrom(await _history(id));

  Future<List<Object?>> _history(String id) async =>
      switch (await _send('drafts/$id/history')) {
        {'versions': final List<Object?> all} => all,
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
      (await proposeMarked(id, request)).$1;

  /// [propose], with what the text should show of the answer.
  Future<(Outcome, SignalKind?)> proposeMarked(String id, Json request) async {
    final answer = await _send('drafts/$id/propose', request);
    return (Outcome.of(answer), signalOf(answer));
  }

  /// Accepts or rejects a part of [proposal]; the rest goes on waiting. To
  /// accept, [words] are its stretch with the accepted changes made; to
  /// reject, with those that are left. Throws [StaleDraft] when Claude revised
  /// it meanwhile.
  Future<DraftState> settle(
    String id,
    Proposal proposal,
    String words, {
    required bool accept,
  }) async => _state(
    await _send(
      'drafts/$id/proposals/${proposal.id}/${accept ? 'accept' : 'reject'}',
      {'rev': proposal.rev, accept ? 'text' : 'replacement': words},
    ),
  );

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

  /// What waits for the owner. While a screenshot runs, the server answers only
  /// when it is done.
  Future<HeldListing> held(String id) async =>
      _read<HeldListing>(readHeld, await _send('drafts/$id/held'));

  /// Takes the screenshots of [hold] again that could not be taken.
  Future<void> retryHeld(String id, String hold) =>
      _send('drafts/$id/held', {'retry': hold});

  /// Lets go of answers that came, or that failed.
  Future<void> collect(String id, List<String> holds) =>
      _send('drafts/$id/held', {'collect': holds});

  /// Opens a window on the PC where the owner logs in to [origin].
  Future<void> login(String id, String hold, String origin) =>
      _send('drafts/$id/held/$hold/login', {'origin': origin});

  /// Allows [request]: all of it, or [only] these writes.
  Future<void> grant(String request, {List<List<String>>? only}) =>
      _send('captures/$request/grant', {'allow': ?only});

  /// Refuses [request].
  Future<void> deny(String request) =>
      _send('captures/$request/deny', const {});

  /// The page as [request] found it, with the button outlined.
  Future<Uint8List> shot(String request) => _bytes('captures/$request/shot');

  /// The approved text, printed.
  Future<Uint8List> pdf(String id) => _bytes('drafts/$id/export.pdf');

  /// [pdf], with the file name the server gives it.
  Future<ExportFile> export(String id) async {
    final response = await _get('drafts/$id/export.pdf');
    return (
      name: exportName(response.headers['content-disposition']),
      bytes: response.bodyBytes,
    );
  }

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

  Future<Uint8List> _bytes(String path) async => (await _get(path)).bodyBytes;

  Future<http.Response> _get(String path) async {
    final response = await _http.get(_base.resolve('/api/$path'));
    if (response.statusCode >= 300) throw _refusal(response);
    return response;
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
