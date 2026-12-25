/// The capture spec (what to open, click, wait for, highlight and shoot) and
/// the grants that widen it.
///
/// A spec is `url` plus ordered `steps`: click and wait steps and one
/// `highlight`, shot at the end. A walkthrough (kuhy, 2026-11-27) is one
/// browser run for several shots: its steps also hold `shot` steps, each taken
/// from the state the previous steps left, and `goto` steps (another URL of
/// kuhy's). Steps before the first shot are setup, never shot. A `fresh` shot
/// opens its own `url` in a new incognito context (logged out: a login page)
/// and leaves the session alone. `device` is "desktop" (default) or "phone". A
/// `type` step (kuhy, 2026-12-04) types into one form field; like a click on a
/// field, it asks kuhy first. Click targets and highlights are aims; a shot
/// step's highlight may be several labelled marks.
library;

import 'package:draft_studio_server/src/capture/aim.dart';
import 'package:draft_studio_server/src/capture/device.dart' show devices;
import 'package:draft_studio_server/src/capture/marks.dart';
import 'package:draft_studio_server/src/capture/urls.dart';
import 'package:draft_studio_server/src/capture/volatile.dart' show Request;
import 'package:draft_studio_server/src/errors.dart';
import 'package:draft_studio_server/src/json.dart';
import 'package:meta/meta.dart';

export 'package:draft_studio_server/src/capture/aim.dart'
    show Aim, SpecError, maxText;

/// What a shot or a spec may be called.
final nameRe = RegExp(r'^[a-z0-9][a-z0-9-]{0,59}$');

/// The most steps of one spec.
const maxSteps = 40;

/// The step kinds.
const kinds = ['click', 'wait', 'goto', 'shot', 'type'];

/// A click's `lands`: the origin root of the page it is on.
const home = 'home';

/// The keys of a shot step.
const shotKeys = {'name', 'highlight', 'fresh', 'url'};

/// The keys of a type step.
const typeKeys = {'into', 'text'};

bool _equal(List<Object?> a, List<Object?> b) =>
    a.length == b.length &&
    Iterable<int>.generate(a.length).every((i) => a[i] == b[i]);

/// click [aim] | wait for [text] | goto [text] (a URL) | shot named [text]
/// (highlight [aim]) | type [typed] into the field [aim].
///
/// [text] is always the readable form (a permission card's stepText); a plain
/// click keeps [aim] null and aims at [text].
@immutable
final class Step {
  /// A step of [kind].
  const new(
    this.kind,
    this.text, {
    this.aim,
    this.fresh = false,
    this.url,
    this.lands,
    this.typed,
    this.marks = const [],
  });

  /// One of [kinds].
  final String kind;

  /// The readable form.
  final String text;

  /// The exact target.
  final Aim? aim;

  /// A shot taken logged out at its own [url].
  final bool fresh;

  /// The page of a fresh shot.
  final String? url;

  /// Where a click leads ([home] or a URL): a skipped click opens it.
  final String? lands;

  /// What a type step types.
  final String? typed;

  /// A shot's marks beyond one plain highlight ([aim] is then the first's).
  final List<Mark> marks;

  /// What a click step clicks.
  Aim get target => aim ?? Aim(text: text);

  /// What a shot step marks: its marks, else its one plain highlight.
  List<Mark> get framed {
    if (marks.isNotEmpty) return marks;
    final only = aim;
    return [if (only != null) Mark(only)];
  }

  /// The wire shape [parse] reads back.
  Json toJson() => switch (kind) {
    'shot' => {
      'shot': <String, Object?>{
        'name': text,
        'highlight': marksJson(framed),
        if (fresh) ...{'fresh': true, 'url': url},
      },
    },
    'click' => {
      'click': target.toJson(),
      if (lands?.isNotEmpty ?? false) 'lands': lands,
    },
    'type' => {
      'type': {'into': target.toJson(), 'text': typed},
    },
    _ => {kind: text},
  };

  List<Object?> get _parts => [kind, text, aim, fresh, url, lands, typed];

  @override
  bool operator ==(Object other) =>
      other is Step &&
      _equal(other._parts, _parts) &&
      _equal(other.marks, marks);

  @override
  int get hashCode => Object.hashAll([..._parts, ...marks]);

  @override
  String toString() => 'Step(${toJson()})';
}

/// Open [url], run [steps]; shoot each shot step, or (none) outline [highlight]
/// at the end. Each shot is saved as `<shot name>-<sha12>.png`; a spec without
/// shot steps saves `<name>-...`.
@immutable
final class Spec {
  /// A spec of the page [url], called [name].
  const new(
    this.url,
    this.name, {
    this.steps = const [],
    this.highlight,
    this.device = 'desktop',
  });

  /// The page to open.
  final String url;

  /// What the shot is called.
  final String name;

  /// What to do there.
  final List<Step> steps;

  /// What the one shot of a plain spec marks.
  final Aim? highlight;

  /// "desktop" or "phone".
  final String device;

  /// A walkthrough: the steps name their own shots.
  bool get walk => steps.any((s) => s.kind == 'shot');

  /// The steps the runner runs: a spec without shot steps ends with its one
  /// implicit shot.
  List<Step> plan() =>
      walk ? steps : [...steps, Step('shot', name, aim: highlight)];

  /// The wire shape [parse] reads back.
  Json toJson() => {
    'url': url,
    'name': name,
    'steps': [for (final step in steps) step.toJson()],
    'highlight': highlight?.toJson(),
    if (device != 'desktop') 'device': device,
  };

  @override
  bool operator ==(Object other) =>
      other is Spec &&
      other.url == url &&
      other.name == name &&
      other.highlight == highlight &&
      other.device == device &&
      _equal(other.steps, steps);

  @override
  int get hashCode =>
      Object.hash(url, name, highlight, device, Object.hashAll(steps));

  @override
  String toString() => 'Spec(${toJson()})';
}

/// kuhy's yes for one step: the refused click itself, and/or these exact
/// requests, once each.
@immutable
base class Grant {
  /// A yes for [step].
  const new(this.step, {required this.click, this.requests = const []});

  /// Inverse of [toJson].
  factory fromJson(Json raw) => Grant(
    (raw['step']! as num).toInt(),
    click: raw['click']! as bool,
    requests: _requests(raw),
  );

  /// The step's index.
  final int step;

  /// The click is covered.
  final bool click;

  /// The requests covered.
  final List<Request> requests;

  /// The JSON form stored in a pending record.
  Json toJson() => {
    'step': step,
    'click': click,
    'requests': [
      for (final (method, url) in requests) [method, url],
    ],
  };

  static List<Request> _requests(Json raw) => [
    for (final pair in raw['requests']! as List<Object?>) _request(pair),
  ];

  static Request _request(Object? pair) {
    if (pair case [final String method, final String url]) return (method, url);
    throw const ValueError('not a (method, url) pair');
  }

  @override
  bool operator ==(Object other) =>
      other is Grant &&
      other.runtimeType == runtimeType &&
      other.step == step &&
      other.click == click &&
      _equal(other.requests, requests);

  @override
  int get hashCode =>
      Object.hash(runtimeType, step, click, Object.hashAll(requests));

  @override
  String toString() =>
      '${this is Denial ? 'Denial' : 'Grant'}'
      '($step, $click, $requests)';
}

/// kuhy's no for one refusal, kept for the whole run: it only blocks, so
/// repeating it is safe.
///
/// [requests] stay failed (never sent) on every step and no longer stop the
/// capture; [click] ends the capture at [step], which is shot before the
/// refused click, target outlined.
final class Denial extends Grant {
  /// A no for [step].
  const new(super.step, {required super.click, super.requests});

  /// Inverse of [toJson].
  factory fromJson(Json raw) {
    final grant = Grant.fromJson(raw);
    return Denial(grant.step, click: grant.click, requests: grant.requests);
  }
}

bool _webUrl(Object? value) {
  if (value is! String) return false;
  try {
    final parts = urlsplit(value);
    return (parts.scheme == 'http' || parts.scheme == 'https') &&
        parts.netloc.isNotEmpty;
  } on ValueError {
    return false;
  }
}

/// A shot name; a number counts, as Python read it through `str`.
String _name(Object? value, String detail) {
  final name = switch (value) {
    String() => value,
    int() => '$value',
    _ => null,
  };
  if (name == null || !nameRe.hasMatch(name)) throw SpecError(detail);
  return name;
}

Step _shot(Object? raw, String detail) {
  if (raw is! Map<String, Object?> ||
      raw.keys.any((k) => !shotKeys.contains(k))) {
    throw SpecError(detail);
  }
  final name = _name(raw['name'], detail);
  final fresh = raw.containsKey('fresh') ? raw['fresh'] : false;
  final url = raw['url'];
  if (fresh is! bool || fresh != (url != null) || (fresh && !_webUrl(url))) {
    throw SpecError(detail);
  }
  final marks = parseMarks(raw['highlight'], detail);
  return Step(
    'shot',
    name,
    aim: marks.firstOrNull?.aim,
    fresh: fresh,
    url: fresh ? url! as String : null,
    marks: marks.length == 1 && marks.first.plain ? const [] : marks,
  );
}

Step _click(Object? value, Object? lands, String detail) {
  if (lands != null && lands != home && !_webUrl(lands)) {
    throw SpecError(detail);
  }
  final aim = parseAim(value, detail);
  return Step(
    'click',
    aim.label(),
    aim: aim.plain ? null : aim,
    lands: lands as String?,
  );
}

Step _type(Object? raw, String detail) {
  if (raw is! Map<String, Object?> ||
      raw.length != typeKeys.length ||
      !typeKeys.every(raw.containsKey)) {
    throw SpecError(detail);
  }
  final aim = parseAim(raw['into'], detail);
  final typed = cleanText(raw['text'], detail);
  return Step('type', '${aim.label()} ← „$typed”', aim: aim, typed: typed);
}

Step _step(int index, Object? raw) {
  final detail = 'step-$index';
  if (raw is! Map<String, Object?>) throw SpecError(detail);
  if (raw.length == 2 && raw.containsKey('click') && raw.containsKey('lands')) {
    return _click(raw['click'], raw['lands'], detail);
  }
  if (raw.length != 1) throw SpecError(detail);
  final MapEntry(key: kind, :value) = raw.entries.first;
  return switch (kind) {
    'click' => _click(value, null, detail),
    'wait' => Step(kind, cleanText(value, detail)),
    'goto' when _webUrl(value) => Step(kind, value! as String),
    'shot' => _shot(value, detail),
    'type' => _type(value, detail),
    _ => throw SpecError(detail),
  };
}

List<Step> _steps(Object? raw) {
  if (raw is! List<Object?> || raw.length > maxSteps) {
    throw const SpecError('steps');
  }
  final steps = [for (final (i, step) in raw.indexed) _step(i, step)];
  final names = <String>{};
  for (final (i, step) in steps.indexed) {
    if (step.kind == 'shot' && !names.add(step.text)) {
      throw SpecError('step-$i');
    }
  }
  return steps;
}

/// A validated [Spec], or [SpecError] naming the first bad field.
Spec parse(Object? body) {
  if (body is! Map<String, Object?>) throw const SpecError('body');
  final url = body['url'];
  if (!_webUrl(url)) throw const SpecError('url');
  final name = body['name'];
  if (name is! String || !nameRe.hasMatch(name)) {
    throw const SpecError('name');
  }
  final steps = _steps(body.containsKey('steps') ? body['steps'] : const []);
  final highlight = body['highlight'];
  // A walkthrough highlights per shot.
  if (highlight != null && steps.any((s) => s.kind == 'shot')) {
    throw const SpecError('highlight');
  }
  final aim = highlight == null ? null : parseAim(highlight, 'highlight');
  final device = body.containsKey('device') ? body['device'] : 'desktop';
  if (device is! String || !devices.containsKey(device)) {
    throw const SpecError('device');
  }
  return Spec(
    url! as String,
    name,
    steps: steps,
    highlight: aim,
    device: device,
  );
}
