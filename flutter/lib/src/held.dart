/// What an answer of Claude waits for: a permission, a login, or its turn.
library;

import 'package:draft_studio/src/models.dart';
import 'package:draft_studio/src/signals.dart';

/// Something that a page wanted to send, stopped until the owner decides.
class HeldWrite {
  /// Reads [pair], the method and the address. [announces] is the method that
  /// a preflight asks for.
  new(this.pair, {String? announces})
    : isPreflight = pair.first == 'OPTIONS' && (announces ?? '').isNotEmpty,
      _announces = announces;

  /// The method and the address as the server named them: it wants them back
  /// word for word.
  final List<String> pair;

  /// Whether the page only asks first if it may send.
  final bool isPreflight;

  final String? _announces;

  /// What would be sent.
  String get method => isPreflight ? _announces!.toUpperCase() : pair.first;

  /// Where it would go.
  String get url => pair.last;
}

/// One step of a screenshot that needs the owner's permission.
class HeldRequest {
  const new _({
    required this.id,
    required this.reason,
    required this.detail,
    required this.writes,
  });

  static HeldRequest? _from(Object? json) => switch (json) {
    {
      'id': final String id,
      'reason': final String reason,
      'detail': final String detail,
    } =>
      HeldRequest._(
        id: id,
        reason: reason,
        detail: detail,
        writes: _writes(json['blocked'], json['announces']),
      ),
    _ => null,
  };

  /// Nothing when one of them cannot be read: then only all or none is asked.
  static List<HeldWrite> _writes(Object? blocked, Object? announces) {
    final said = announces is List<Object?> ? announces : const <Object?>[];
    final out = <HeldWrite>[];
    for (final (index, pair)
        in (blocked is List<Object?> ? blocked : const <Object?>[]).indexed) {
      if (pair case [final String method, final String url]) {
        final first = index < said.length ? said[index] : null;
        out.add(
          HeldWrite([method, url], announces: first is String ? first : null),
        );
      } else {
        return const [];
      }
    }
    return out;
  }

  /// The request's id.
  final String id;

  /// Why it was stopped, as the server calls it.
  final String reason;

  /// The words of the button, or what would be sent.
  final String detail;

  /// What the page wanted to send. Empty when a press itself was stopped.
  final List<HeldWrite> writes;

  /// The reason in words.
  String get why => switch (reason) {
    'deny-list' => 'Claude wants to press a button that may do harm:',
    'submit' => 'Claude wants to press a button that sends a form:',
    'input' => 'Claude wants to type into a field:',
    'form-submit' => 'The page wants to send a form:',
    _ => 'The page wants to send something:',
  };
}

/// An answer that waits for the owner.
class HeldAnswer {
  const new _({
    required this.id,
    required this.span,
    required this.requests,
    required this.logins,
    required this.isBusy,
    required this.tries,
    required this.failedShots,
  });

  static HeldAnswer? _from(Object? json) => switch (json) {
    {
      'id': final String id,
      'requests': final List<Object?> requests,
      'login': final List<Object?> logins,
      'busy': final bool busy,
      'tries': final int tries,
      'failed': final List<Object?> failed,
    } =>
      HeldAnswer._(
        id: id,
        span: switch (json) {
          {'from': final int from, 'to': final int to} => (from, to),
          _ => null,
        },
        requests: [...requests.map(HeldRequest._from).nonNulls],
        logins: [...logins.whereType<String>()],
        isBusy: busy,
        tries: tries,
        failedShots: [
          for (final shot in failed)
            if (shot case {
              'key': final String key,
              'reason': final String reason,
            })
              (key, reason),
        ],
      ),
    _ => null,
  };

  /// The answer's id.
  final String id;

  /// The place in the text that it is about; null for a first text.
  final (int, int)? span;

  /// The permissions it needs.
  final List<HeldRequest> requests;

  /// The sites where the owner must log in on the PC.
  final List<String> logins;

  /// Whether it waits for another screenshot to end.
  final bool isBusy;

  /// Counts the attempts, also those that changed nothing.
  final int tries;

  /// The screenshots that could not be taken, when none could.
  final List<(String key, String reason)> failedShots;

  /// [failedShots] as words: `key (reason)`.
  List<String> get failed => [
    for (final (key, reason) in failedShots) '$key ($reason)',
  ];
}

/// An answer that waits no longer.
class ReleasedAnswer {
  const new _(this.id, this.outcome, this.signal);

  static ReleasedAnswer? _from(Object? json) => switch (json) {
    {'id': final String id} => ReleasedAnswer._(
      id,
      Outcome.of(json),
      signalOf(json),
    ),
    _ => null,
  };

  /// The id that it had while it waited.
  final String id;

  /// What became of it.
  final Outcome outcome;

  /// What the text should show of it.
  final SignalKind? signal;
}

/// All that waits in a draft, and all that came since the last look.
typedef HeldListing = ({List<HeldAnswer> held, List<ReleasedAnswer> released});

/// Reads the server's list; throws a [FormatException] on any other thing.
HeldListing readHeld(Object? json) => switch (json) {
  {
    'held': final List<Object?> held,
    'released': final List<Object?> released,
  } =>
    (
      held: [...held.map(HeldAnswer._from).nonNulls],
      released: [...released.map(ReleasedAnswer._from).nonNulls],
    ),
  _ => throw const FormatException('not a list of answers'),
};
