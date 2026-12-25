/// Named capture failures. Each maps to one HTTP status and an `error` code
/// plus extra fields.
library;

import 'dart:typed_data';

import 'package:draft_studio_server/src/errors.dart';
import 'package:draft_studio_server/src/json.dart';

/// The base: [status], [code] and the extra JSON fields the response carries.
class CaptureError extends MessageError {
  /// A failure whose response also carries [extra].
  new([this.extra = const {}]);

  /// The HTTP status.
  int get status => 500;

  /// The `error` field of the response.
  String get code => 'capture';

  /// The other fields of the response.
  final Json extra;

  /// (shot name, PNG) of the shots the run took before it failed: a walk keeps
  /// them, only later shots are failed.
  List<(String, Uint8List)> taken = [];

  @override
  String get message => extra.isEmpty ? code : '$code $extra';
}

/// A step was refused; the service turns it into a pending permission request.
class NeedsPermission extends CaptureError {
  /// [step] was refused for [reason]; [blocked] are (method, url) requests and
  /// [shot] shows the page at that moment.
  new(
    this.step,
    this.reason,
    this.detail,
    this.blocked,
    this.shot, {
    List<String?>? announces,
  }) : announces = announces ?? List.filled(blocked.length, null);

  @override
  int get status => 409;

  @override
  String get code => 'needs-permission';

  /// The index of the refused step.
  final int step;

  /// Why it was refused.
  final String reason;

  /// What the card shows about it.
  final String detail;

  /// The (method, url) requests that were failed.
  final List<(String, String)> blocked;

  /// The PNG of the page.
  final Uint8List shot;

  /// Per blocked request, what it announced itself to be, or null.
  final List<String?> announces;
}

/// The page asks for a login; kuhy runs the login command on it.
class LoginRequired extends CaptureError {
  /// [url] of [origin] wants a login.
  new(String origin, String url) : super({'origin': origin, 'url': url});

  @override
  int get status => 409;

  @override
  String get code => 'login-required';
}

/// The capture profile is held by the login window or another capture.
class ProfileBusy extends CaptureError {
  /// The profile is in use.
  new([super.extra]);

  @override
  int get status => 409;

  @override
  String get code => 'profile-busy';
}

/// No visible element shows the text (step null = the highlight).
class NoTarget extends CaptureError {
  /// [step] found no [text]; [seen] is what the page does show.
  new(int? step, String text, List<String> seen)
    : super({'step': step, 'text': text, 'seen': seen});

  @override
  int get status => 422;

  @override
  String get code => 'no-target';
}

/// The element is gone or another one (a banner, a modal) sits over its centre.
class Covered extends CaptureError {
  /// The target [text] cannot be hit.
  new(String text) : super({'text': text});

  @override
  int get status => 422;

  @override
  String get code => 'covered-target';
}

/// Several visible elements match; the spec must name a unique one (`within`,
/// `nth`).
class Ambiguous extends CaptureError {
  /// [step] found [count] matches of [text]; [seen] is what surrounds each, in
  /// document order, so Claude can pick a scope or an ordinal.
  new(int? step, String text, int count, List<String> seen)
    : super({'step': step, 'text': text, 'count': count, 'seen': seen});

  @override
  int get status => 422;

  @override
  String get code => 'ambiguous-target';
}

/// A type step aims at no form field or at a password field: never typed.
class NotTypable extends CaptureError {
  /// [step] cannot type into [text]; [why] is "not-a-field" or "secret".
  new(int step, String text, String why)
    : super({'step': step, 'text': text, 'why': why});

  @override
  int get status => 422;

  @override
  String get code => 'not-typable';
}

/// Chromium exited or broke the DevTools protocol.
class ChromiumFailed extends CaptureError {
  /// It failed as [detail] says.
  new(String detail) : super({'detail': detail});

  @override
  int get status => 502;

  @override
  String get code => 'chromium-failed';
}

/// A target refused request interception: it never runs or gets shot.
class Unguarded extends CaptureError {
  /// The target of [kind] (page, iframe, worker...) refused.
  new(String kind, String detail) : super({'kind': kind, 'detail': detail});

  @override
  int get status => 502;

  @override
  String get code => 'unguarded-target';
}

/// No executable chromium at the configured path.
class NoChromium extends CaptureError {
  /// There is no chromium.
  new([super.extra]);

  @override
  int get status => 503;

  @override
  String get code => 'no-chromium';
}

/// The whole capture ran past its deadline.
class CaptureTimeout extends CaptureError {
  /// It took too long.
  new([super.extra]);

  @override
  int get status => 504;

  @override
  String get code => 'timeout';
}

/// A granted write could not be journaled: it was failed, never sent
/// unjournaled.
class Unjournaled extends CaptureError {
  /// The journal failed as [detail] says.
  new(String detail) : super({'detail': detail});

  @override
  String get code => 'unjournaled';
}
