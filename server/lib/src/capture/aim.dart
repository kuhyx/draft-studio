/// What a click or a highlight aims at, exactly: never a fuzzy or "closest"
/// match.
///
/// An aim is a visible text (`"Domeny"`), or an object:
///
///     {"text": "<exact label>" | "role": "button",   one of the two
///      "within": "<exact label>",                    optional scope
///      "nth": n}                                     1 = first, -1 = last
///
/// `text` matches text, aria-label, title, alt, button value or placeholder
/// (case and whitespace folded), mapped to the clickable element. `role:
/// "button"` is every visible button, for icon-only ones such as a table row's
/// menu. `within` must be shown by exactly one element; the scope is the
/// smallest element around it that holds a candidate. Several candidates left
/// is `ambiguous-target`, none is `no-target`: nothing is guessed.
library;

import 'package:draft_studio_server/src/errors.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:meta/meta.dart';

/// The longest label.
const maxText = 200;

/// The largest ordinal, either way.
const maxNth = 50;

/// The roles an aim may name.
const roles = ['button'];

/// The keys an aim object may have.
const aimKeys = {'text', 'role', 'within', 'nth'};

/// The characters Python's `str.split` and `strip` treat as space, for a
/// character class: unlike Dart's `trim` it has 0x1C-0x1F and lacks U+FEFF.
const pySpace =
    r'\x09-\x0d\x1c-\x20\x85\xa0\u1680\u2000-\u200a\u2028\u2029'
    r'\u202f\u205f\u3000';

final _ends = RegExp('^[$pySpace]+|(?<![$pySpace])[$pySpace]+\$');

/// Python's `str.strip()`.
String pyStrip(String text) => text.replaceAll(_ends, '');

/// The spec is malformed; [detail] names the field.
class SpecError extends ValueError {
  /// [detail] is wrong.
  const new(this.detail) : super(detail);

  /// The field that is wrong.
  final String detail;
}

/// One exact target: [text] or [role], optionally inside [within], optionally
/// the [nth] match.
@immutable
final class Aim {
  /// An aim; the parts left out are null.
  const new({this.text, this.role, this.within, this.nth});

  /// The exact label.
  final String? text;

  /// The role, for elements with no text.
  final String? role;

  /// The label of the scope.
  final String? within;

  /// Which match: 1 = first, -1 = last.
  final int? nth;

  /// Only a text: written as a bare string, as specs always did.
  bool get plain => role == null && within == null && nth == null;

  /// The human-readable form (permission cards, errors Claude reads).
  String label() {
    final own = text;
    final base = own == null || own.isEmpty ? role ?? 'None' : own;
    final scoped = within == null ? base : '$base within „$within”';
    return nth == null ? scoped : '$scoped #$nth';
  }

  /// The wire shape [parseAim] reads back.
  Object toJson() => plain
      ? text ?? 'None'
      : <String, Object?>{
          'text': ?text,
          'role': ?role,
          'within': ?within,
          'nth': ?nth,
        };

  /// The object the page script's `__ds.aim` takes.
  Json js() => {'text': text, 'role': role, 'within': within, 'nth': nth};

  @override
  bool operator ==(Object other) =>
      other is Aim &&
      other.text == text &&
      other.role == role &&
      other.within == within &&
      other.nth == nth;

  @override
  int get hashCode => Object.hash(text, role, within, nth);

  @override
  String toString() => 'Aim($text, $role, $within, $nth)';
}

/// A non-empty label up to [maxText] characters, stripped; [SpecError] naming
/// [detail] otherwise.
String cleanText(Object? value, String detail) {
  if (value is! String || value.length > maxText) throw SpecError(detail);
  final text = pyStrip(value);
  return text.isEmpty ? throw SpecError(detail) : text;
}

int? _nth(Object? value, String detail) {
  if (value == null) return null;
  if (value is! int || value == 0 || value.abs() > maxNth) {
    throw SpecError(detail);
  }
  return value;
}

/// A validated [Aim], or [SpecError] naming [detail].
Aim parseAim(Object? raw, String detail) {
  if (raw is! Map<String, Object?>) return Aim(text: cleanText(raw, detail));
  final role = raw.containsKey('role') ? raw['role'] : 'button';
  if (raw.keys.any((k) => !aimKeys.contains(k)) ||
      raw.containsKey('text') == raw.containsKey('role') ||
      !roles.contains(role)) {
    throw SpecError(detail);
  }
  return Aim(
    text: raw.containsKey('text') ? cleanText(raw['text'], detail) : null,
    within: raw.containsKey('within') ? cleanText(raw['within'], detail) : null,
    role: raw.containsKey('role') ? role! as String : null,
    nth: _nth(raw['nth'], detail),
  );
}
