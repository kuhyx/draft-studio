/// What a capture may click and where it must stop.
///
/// A capture reads pages, it never acts on them. A click is refused (and
/// becomes a permission request) when its target is a form field, a form's
/// submit button, or its label matches the pl+en deny-list below. Labels are
/// compared after [normalize], by word start, so "ZAPŁAĆ", "zapłać teraz" and
/// "Orders" all hit. Over-blocking is fine: it only asks kuhy.
library;

import 'package:draft_studio_server/src/capture/aim.dart' show pySpace;
import 'package:draft_studio_server/src/capture/policy_fold.dart';
import 'package:draft_studio_server/src/capture/urls.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:meta/meta.dart';

/// The word starts that are never clicked without a yes.
const List<String> deny = [
  'zaplac', 'place', 'zamawiam', 'zamow', 'kup', 'oplac', 'usun', 'anuluj', //
  'zakoncz udostepnianie', 'wyloguj', 'potwierdz', 'pay', 'order', 'buy',
  'delete', 'cancel', 'remove', 'confirm', 'submit', 'logout', 'log out',
  'sign out', 'end shar', 'stop shar',
];

final List<(String, RegExp)> _denied = [
  for (final stem in deny)
    (stem, RegExp('(?<![a-z0-9])${stem.replaceAll(' ', r'\s+')}')),
];
final _loginPath = RegExp(
  r'/(login|log-in|signin|sign-in|logowanie|zaloguj|auth)(/|\.[a-z]+)?$',
);
final _spaces = RegExp('[$pySpace]+');

/// Code point -> folded form, unpacked from [foldRuns].
final Map<int, String> _folds = () {
  final folds = <int, String>{};
  var start = 0;
  for (final run in foldRuns.split(' ')) {
    final [gap, length, value] = run.split(':');
    start += int.parse(gap, radix: 36);
    final text = Uri.decodeComponent(value);
    final counts = length.startsWith('+');
    for (var i = 0; i < int.parse(length); i++) {
      folds[start + i] = counts
          ? String.fromCharCode(text.codeUnitAt(0) + i)
          : text;
    }
  }
  return folds;
}();

/// Python's truthiness, for what a page script hands over.
bool _truthy(Object? value) => switch (value) {
  null || false || 0 || '' => false,
  List(isEmpty: true) || Map(isEmpty: true) => false,
  _ => true,
};

/// The element a click would hit, as the page script describes it.
@immutable
final class Target {
  /// The element [ref] of kind [tag].
  const new({
    required this.ref,
    required this.tag,
    this.text = '',
    this.aria = '',
    this.title = '',
    this.value = '',
    this.submit = false,
    this.field = false,
    this.secret = false,
  });

  /// From the page script's plain object; unknown keys are ignored.
  factory fromJs(Json raw) {
    String word(String key) => _truthy(raw[key]) ? '${raw[key]}' : '';
    return Target(
      ref: (raw['ref']! as num).toInt(),
      tag: word('tag'),
      text: word('text'),
      aria: word('aria'),
      title: word('title'),
      value: word('value'),
      submit: _truthy(raw['submit']),
      field: _truthy(raw['field']),
      secret: _truthy(raw['secret']),
    );
  }

  /// The page script's handle for it.
  final int ref;

  /// Its tag name.
  final String tag;

  /// Its visible text.
  final String text;

  /// Its aria-label.
  final String aria;

  /// Its title.
  final String title;

  /// Its value.
  final String value;

  /// A form's submit button.
  final bool submit;

  /// A form field.
  final bool field;

  /// A password field: a type step never types into it.
  final bool secret;

  List<Object> get _parts => [
    ref, tag, text, aria, title, value, submit, field, secret, //
  ];

  @override
  bool operator ==(Object other) =>
      other is Target &&
      Iterable<int>.generate(_parts.length)
          .every((i) => other._parts[i] == _parts[i]);

  @override
  int get hashCode => Object.hashAll(_parts);
}

/// Why a click needs kuhy's permission: reason input | submit | deny-list.
@immutable
final class Refusal {
  /// Refused for [reason], [detail] for the UI.
  const new(this.reason, this.detail);

  /// input, submit or deny-list.
  final String reason;

  /// What the UI shows.
  final String detail;

  @override
  bool operator ==(Object other) =>
      other is Refusal && other.reason == reason && other.detail == detail;

  @override
  int get hashCode => Object.hash(reason, detail);

  @override
  String toString() => 'Refusal($reason, $detail)';
}

/// Casefolded, diacritics stripped (ł -> l), whitespace collapsed. A non-ASCII
/// character that folds to no ASCII letter, digit or space stays as it is.
///
/// Case is folded again after decomposing: "𝐃" only then becomes "D", which
/// slipped past the deny-list in Python.
String normalize(String text) => _plain(text, (folded) => folded.toLowerCase());

/// [normalize], with [again] applied to what a non-ASCII character folds to.
String _plain(String text, String Function(String folded) again) {
  final plain = StringBuffer();
  for (final rune in text.runes) {
    if (rune < 0x80) {
      plain.write(String.fromCharCode(rune).toLowerCase());
    } else {
      final folded = _folds[rune];
      plain.write(folded == null ? String.fromCharCode(rune) : again(folded));
    }
  }
  return plain.toString().split(_spaces).where((w) => w.isNotEmpty).join(' ');
}

/// Null when the click is safe, else the reason it needs permission.
Refusal? refusal(Target target) {
  if (target.field) return Refusal('input', target.tag);
  if (target.submit) return Refusal('submit', target.tag);
  for (final label in [target.text, target.aria, target.title, target.value]) {
    // Both forms: a styled capital may also end what stands before a stem.
    final forms = [normalize(label), _plain(label, (folded) => folded)];
    for (final (stem, pattern) in _denied) {
      if (forms.any(pattern.hasMatch)) return Refusal('deny-list', stem);
    }
  }
  return null;
}

/// The path looks like a login page's (the URL kuhy aims at, or the one a
/// redirect landed on).
bool isLoginUrl(String url) =>
    _loginPath.hasMatch(urlsplit(url).path.toLowerCase());

/// A visible password field, or a login-looking path, means kuhy must log in
/// first.
bool isLoginPage(String url, bool hasPassword) =>
    hasPassword || isLoginUrl(url);

/// scheme://host[:port] of a URL.
String origin(String url) {
  final parts = urlsplit(url);
  return '${parts.scheme}://${parts.netloc}';
}
