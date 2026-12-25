/// The network guard every target shares: what may leave chromium, and what is
/// still on its way.
///
/// Fetch.enable pauses every request at the Request stage, before anything is
/// sent: once per attached target (pages, popups, frames, workers; a dedicated
/// worker rides on its frame's, arm.dart) and once more browser-wide
/// (arm.dart openPage), which still holds a request after its tab's session is
/// gone (a goodbye beacon of a tab being closed). The guard continues GET/HEAD
/// and fails everything else with BlockedByClient, except the CORS preflight of
/// a read (preflight.dart). While a click is being watched, a refused request
/// is reported back (and becomes a permission request); outside a click (page
/// load, waits, shutdown) it is failed and only logged. A granted step lists
/// exact (method, url) pairs (but for per-run URL tokens, volatile.dart), each
/// let through once; the same request paused again by the second interception
/// layer keeps its first verdict. A granted write is journaled right before it
/// is continued (spent.dart), so a decision re-run after a restart never sends
/// it a second time.
///
/// Chromium announces a request (Network.requestWillBeSent) as soon as the page
/// starts it, but a starved CPU can pause it much later. A write announced and
/// not yet paused, failed or finished is `pending`: page.dart does not call a
/// click settled while one is, and a click that ends with one still pending
/// reports it as refused (fail closed), never as a success.
library;

import 'package:draft_studio_server/src/capture/cdp.dart';
import 'package:draft_studio_server/src/capture/errors.dart';
import 'package:draft_studio_server/src/capture/preflight.dart' as preflight;
import 'package:draft_studio_server/src/capture/spent.dart' as spent;
import 'package:draft_studio_server/src/capture/volatile.dart' as volatile;
import 'package:draft_studio_server/src/capture/volatile.dart' show Request;
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/log.dart';

/// The methods that only read.
const safeMethods = ['GET', 'HEAD'];

Request _request(Json params) {
  final request = params['request']! as Json;
  return (
    (request['method']! as String).toUpperCase(),
    request['url']! as String,
  );
}

Json _headers(Json params) => switch ((params['request']! as Json)['headers']) {
  final Json headers => headers,
  _ => <String, Object?>{},
};

/// Answers Fetch.requestPaused for every session and tracks writes still on
/// their way.
class Guard {
  /// Listens on [cdp].
  new(this.cdp, this.clock) {
    cdp
      ..on('Fetch.requestPaused', handle)
      ..on('Network.requestWillBeSent', announced)
      ..on('Network.loadingFailed', settled)
      ..on('Network.loadingFinished', settled);
  }

  /// The DevTools session.
  final Cdp cdp;

  /// Seconds that only go up.
  final double Function() clock;

  /// A click is being watched.
  bool watching = false;

  /// The writes the watched click may still send, once each.
  List<Request> allowed = [];

  /// What the watched click was refused.
  List<Request> blocked = [];

  /// A blocked preflight, and the write it announces (the card).
  Map<Request, String> announces = {};

  /// What was refused outside a click.
  final List<Request> background = [];

  /// When a request was last heard of.
  double last = 0;

  /// networkId to (session, request), for writes not yet paused.
  Map<String, (String, Request)> pending = {};

  /// (networkId, method, url) to whether it was continued.
  final Map<(String, String, String), bool> verdicts = {};

  /// Continue a safe request or an allowed one (once); fail the rest before
  /// they leave.
  ///
  /// Never async: nothing may run between matching a grant and journaling it.
  void handle(Json message) {
    final params = message['params']! as Json;
    final session = message['sessionId'] as String?;
    final key = _request(params);
    final (method, url) = key;
    last = clock();
    final rid = params['requestId']! as String;
    final network = params['networkId'] as String? ?? '';
    pending.remove(network);
    final seen = (network, method, url);
    final verdict = network.isEmpty ? null : verdicts[seen];
    final bool ok;
    if (verdict != null) {
      ok = verdict;
    } else {
      final headers = _headers(params);
      final safe =
          safeMethods.contains(method) ||
          preflight.isReadPreflight(method, headers);
      // A grant matches but for per-run tokens in the URL (volatile.dart).
      final match = watching
          ? allowed.where((a) => volatile.same(a, key)).firstOrNull
          : null;
      ok = safe || match != null;
      if (!safe && match != null) {
        allowed.remove(match);
        // Before it leaves: a resumed re-run never sends it again.
        _journal(session, rid, key);
        log.info('capture: granted $method $url');
      } else if (!ok) {
        (watching ? blocked : background).add(key);
        _announces(key, headers);
        log.info('capture: blocked $method $url');
      }
      if (network.isNotEmpty && !safeMethods.contains(method)) {
        verdicts[seen] = ok;
      }
    }
    if (ok) {
      cdp.send(
        'Fetch.continueRequest',
        session: session,
        params: {'requestId': rid},
      );
    } else {
      _fail(session, rid);
    }
  }

  void _fail(String? session, String rid) => cdp.send(
    'Fetch.failRequest',
    session: session,
    params: {'requestId': rid, 'errorReason': 'BlockedByClient'},
  );

  /// A refused preflight: keep the write it announces, so the card can say what
  /// it was for.
  void _announces(Request key, Json headers) {
    if (key.$1 != 'OPTIONS' || !watching) return;
    final write = preflight.announced(headers);
    // A repeat announcing another write: the first wins.
    if (write != null && write.isNotEmpty) {
      announces.putIfAbsent(key, () => write);
    }
  }

  /// spent.dart: record the granted write durably, or fail it (nothing leaves
  /// unjournaled).
  void _journal(String? session, String rid, Request key) {
    try {
      spent.note(key);
    } on Object catch (e) {
      _fail(session, rid);
      throw Unjournaled('$e');
    }
  }

  /// The page started a request: a write stays pending until it pauses, fails
  /// or finishes.
  void announced(Json message) {
    final params = message['params']! as Json;
    final request = _request(params);
    final (method, url) = request;
    final network = params['requestId']! as String;
    if (safeMethods.contains(method) ||
        verdicts.containsKey((network, method, url))) {
      return; // paused already
    }
    last = clock();
    pending[network] = (message['sessionId'] as String? ?? '', request);
    // A preflight that never pauses is reported as refused too: keep what it
    // announces.
    _announces(request, _headers(params));
  }

  /// Network.loadingFailed / loadingFinished: that request is no longer on its
  /// way.
  void settled(Json message) =>
      pending.remove((message['params']! as Json)['requestId']! as String);

  /// A tab went away: nothing more will be heard about its requests.
  void forget(String session) =>
      pending.removeWhere((_, entry) => entry.$1 == session);

  /// Start watching a click.
  void begin(List<Request> allowed) {
    watching = true;
    this.allowed = [...allowed];
    blocked = [];
    announces = {};
  }

  /// Stop watching; what the click tried to send and was refused, or is still
  /// sending.
  List<Request> end() {
    final out = [
      ...blocked,
      for (final (_, request) in pending.values) request,
    ];
    blocked = [];
    watching = false;
    allowed = [];
    pending = {};
    return out;
  }
}
