/// The aims and steps in Claude's screenshot requests, normalised.
///
/// Structured output makes every schema property required (the prompts' aim),
/// so an unset field arrives as a sentinel: "" for text, role and within, 0
/// for nth. They are normalised away here into the capture API's aim: null (no
/// target), a bare text, or {"text" | "role", "within"?, "nth"?}. Older held
/// records wrote a highlight as a bare string and a step as {"kind", "text"}
/// (no `lands`); both still parse.
library;

import 'package:draft_studio_server/src/errors.dart';
import 'package:draft_studio_server/src/json.dart';

/// Where to aim; "" and 0 mean unset.
typedef Aim4 = ({String text, String role, String within, int nth});

/// One step. `lands` is where a click leads: "" unset, "home", or a URL.
typedef Step3 = ({String kind, Aim4 aim, String lands});

/// The kinds of step Claude may ask for.
const kinds = ['click', 'wait', 'goto'];

/// One request is unusable; [code] is what the drop is recorded as.
class ShotError extends ValueError {
  /// Refuses a request for the reason [code].
  new(this.code) : super(code);

  /// The drop code.
  final String code;
}

/// A stripped string field; `ShotError('bad-spec')` when it is missing or not a
/// string. [fallback] stands in for an absent key only.
String textOf(Map<Object?, Object?> raw, String key, [String? fallback]) {
  final value = raw.containsKey(key) ? raw[key] : fallback;
  if (value is! String) throw ShotError('bad-spec');
  return value.trim();
}

/// The capture API's aim: null for no target, a bare text when that is all.
Object? wireAim(Aim4 aim) {
  final (:text, :role, :within, :nth) = aim;
  if (text.isEmpty && role.isEmpty) return null;
  if (text.isNotEmpty && within.isEmpty && nth == 0) return text;
  return <String, Object?>{
    if (text.isNotEmpty) 'text': text else 'role': role,
    if (within.isNotEmpty) 'within': within,
    if (nth != 0) 'nth': nth,
  };
}

/// Claude's own shape of an aim, every key present.
Json aimJson(Aim4 aim) => {
  'text': aim.text,
  'role': aim.role,
  'within': aim.within,
  'nth': aim.nth,
};

/// A bare string (older records) or Claude's object with sentinels; a text
/// wins over a role.
Aim4 parseAim(Object? raw) {
  if (raw is String) return (text: raw.trim(), role: '', within: '', nth: 0);
  if (raw is! Map) throw ShotError('bad-spec');
  final text = textOf(raw, 'text', '');
  final role = textOf(raw, 'role', '');
  final within = textOf(raw, 'within', '');
  final nth = raw.containsKey('nth') ? raw['nth'] : 0;
  if ((role != '' && role != 'button') || nth is! int) {
    throw ShotError('bad-spec');
  }
  return (text: text, role: text.isEmpty ? role : '', within: within, nth: nth);
}

/// One step; wait and goto keep only their text (goto: the URL), never a lands.
Step3 parseStep(Object? raw) {
  if (raw is! Map) throw ShotError('bad-spec');
  final kind = raw['kind'];
  if (kind is! String || !kinds.contains(kind)) throw ShotError('bad-spec');
  var aim = parseAim(raw);
  var lands = textOf(raw, 'lands', '');
  if (kind != 'click') {
    aim = (text: aim.text, role: '', within: '', nth: 0);
    lands = '';
  }
  final goes =
      lands == '' ||
      lands == 'home' ||
      lands.startsWith('http://') ||
      lands.startsWith('https://');
  if ((aim.text.isEmpty && aim.role.isEmpty) || !goes) {
    throw ShotError('bad-spec');
  }
  return (kind: kind, aim: aim, lands: lands);
}

/// One step in the capture API's form.
Json wireStep(Step3 step) => step.kind != 'click'
    ? {step.kind: step.aim.text}
    : {
        'click': wireAim(step.aim),
        if (step.lands.isNotEmpty) 'lands': step.lands,
      };
