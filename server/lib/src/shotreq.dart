/// Claude's screenshot requests: parse them, check their URL, and swap marker
/// lines for images.
///
/// A request becomes a capture spec only when its URL is written in kuhy's own
/// text: a made-up URL opened on the logged-in capture profile gives a real
/// screenshot of the wrong page, which is a fake image too. Every marker line
/// `[[[IMG:<key>]]]` either becomes the stored image or goes, so no marker ever
/// reaches the client.
library;

import 'package:draft_studio_server/src/capture/spec.dart' show maxText, nameRe;
import 'package:draft_studio_server/src/json.dart';
import 'package:draft_studio_server/src/links.dart' show dropLines;
import 'package:draft_studio_server/src/prompts.dart' show markerLine;
import 'package:draft_studio_server/src/shotaim.dart';
import 'package:meta/meta.dart';

export 'package:draft_studio_server/src/shotaim.dart' show ShotError;

final _marker = RegExp(r'\[\[\[\s*IMG\s*:([^\]\n]*)\]\]\]');
// Any line Claude may have meant as a marker, even a malformed one: it never
// reaches kuhy.
final _markerish = RegExp(r'\[\[\[\s*IMG', caseSensitive: false);
final _url = RegExp(r'''https?://[^\s<>()\[\]"'„”“`]+''');
final _urlTail = RegExp(r'[.,;:!?]+$');
final _slashes = RegExp(r'/+$');
final _altDrop = RegExp(r'[\[\]()<>!\n\r\t`*_]+');
final _space = RegExp(r'\s+');

/// One screenshot Claude asked for; captures sharing a [walk] id run as one
/// walkthrough (`walks.dart`).
@immutable
final class Shot {
  /// A request with every field already checked.
  const new({
    required this.key,
    required this.url,
    required this.steps,
    required this.highlight,
    required this.alt,
    this.walk = '',
    this.fresh = false,
  });

  /// The name its marker line carries.
  final String key;

  /// The page it opens.
  final String url;

  /// What is done on the page before the picture.
  final List<Step3> steps;

  /// What gets the red frame.
  final Aim4 highlight;

  /// The image's alt text.
  final String alt;

  /// The walkthrough it belongs to; "" for none.
  final String walk;

  /// Whether it is taken logged out, on its own URL.
  final bool fresh;

  /// This capture with other steps, another frame or another walk.
  Shot copyWith({List<Step3>? steps, Aim4? highlight, String? walk}) => Shot(
    key: key,
    url: url,
    steps: steps ?? this.steps,
    highlight: highlight ?? this.highlight,
    alt: alt,
    walk: walk ?? this.walk,
    fresh: fresh,
  );

  /// This capture's own steps in the capture API's form.
  List<Json> wireSteps() => [for (final step in steps) wireStep(step)];

  /// The capture API body of a standalone capture.
  Json spec() => {
    'url': url,
    'name': key,
    'steps': wireSteps(),
    'highlight': wireAim(highlight),
  };

  /// Every URL this capture opens: its own, each goto and each click's `lands`
  /// URL.
  List<String> urls() => [
    url,
    for (final step in steps)
      if (step.kind == 'goto') step.aim.text,
    for (final step in steps)
      if (step.lands != '' && step.lands != 'home') step.lands,
  ];

  /// Claude's own shape, stored in a held record and sent back on a fix.
  Json toJson() => {
    'key': key,
    'walk': walk,
    'fresh': fresh,
    'url': url,
    'steps': [
      for (final (:kind, :aim, :lands) in steps)
        <String, Object?>{'kind': kind, ...aimJson(aim), 'lands': lands},
    ],
    'highlight': aimJson(highlight),
    'alt': alt,
  };

  @override
  bool operator ==(Object other) =>
      other is Shot && encode(other.toJson()) == encode(toJson());

  @override
  int get hashCode => encode(toJson()).hashCode;

  @override
  String toString() => 'Shot(${encode(toJson())})';
}

/// Alt text that cannot break the image link: no brackets, no newlines, one
/// line.
String cleanAlt(String alt) {
  final line = alt
      .replaceAll(_altDrop, ' ')
      .split(_space)
      .where((word) => word.isNotEmpty)
      .join(' ');
  return String.fromCharCodes(line.runes.take(maxText));
}

/// A [Shot] from Claude's JSON; [key] pins it (a fix may not rename a capture).
Shot parseShot(Object? raw, {String? key}) {
  if (raw is! Map) throw ShotError('bad-spec');
  final name = key == null || key.isEmpty ? textOf(raw, 'key') : key;
  final steps = raw['steps'];
  final fresh = raw.containsKey('fresh') ? raw['fresh'] : false;
  if (!nameRe.hasMatch(name) || steps is! List || fresh is! bool) {
    throw ShotError('bad-spec');
  }
  final url = textOf(raw, 'url');
  final highlight = parseAim(raw['highlight']);
  final alt = cleanAlt(textOf(raw, 'alt'));
  return Shot(
    key: name,
    url: url,
    steps: [for (final step in steps) parseStep(step)],
    highlight: highlight,
    alt: alt,
    walk: textOf(raw, 'walk', ''),
    fresh: fresh,
  );
}

/// The usable requests by key, and the keys of the bad ones; a repeated key is
/// bad.
(Map<String, Shot>, List<String>) parseShots(List<Object?> raws) {
  final shots = <String, Shot>{};
  final bad = <String>[];
  for (final raw in raws) {
    final Shot shot;
    try {
      shot = parseShot(raw);
    } on ShotError {
      bad.add(raw is Map ? '${raw['key']}' : '?');
      continue;
    }
    if (shots.containsKey(shot.key)) bad.add(shot.key);
    shots[shot.key] = shot;
  }
  shots.removeWhere((key, _) => bad.contains(key));
  return (shots, bad);
}

/// Every http(s) URL written in [text], trailing punctuation and slash removed.
Set<String> urlsIn(String text) => {
  for (final match in _url.allMatches(text))
    match[0]!.replaceFirst(_urlTail, '').replaceFirst(_slashes, ''),
};

/// True only for a URL written in kuhy's text (brief, answers, draft, revised
/// replacement).
bool allowedUrl(String url, String kuhy) =>
    urlsIn(kuhy).contains(url.replaceFirst(_slashes, ''));

/// The keys of the marker lines, in text order, once each.
List<String> markers(String text) =>
    {for (final match in _marker.allMatches(text)) match[1]!.trim()}.toList();

/// [text] with each marker swapped for its image markdown, and the keys of the
/// markers dropped.
///
/// An unresolved marker is cut; a line left blank by the cut goes, with the
/// blank line that only separated it. A line still holding something
/// marker-shaped (malformed) goes whole.
(String, List<String>) substitute(String text, Map<String, String> done) {
  final dropped = <String>{};
  final lines = <String?>[];
  for (final line in text.split('\n')) {
    final keys = [for (final m in _marker.allMatches(line)) m[1]!.trim()];
    dropped.addAll(keys.where((key) => !done.containsKey(key)));
    final out = line.replaceAllMapped(_marker, (m) => done[m[1]!.trim()] ?? '');
    if (_markerish.hasMatch(out)) {
      dropped.add('?');
      lines.add(null);
    } else if (keys.isNotEmpty && out.trim().isEmpty) {
      lines.add(null);
    } else {
      lines.add(out);
    }
  }
  final kept = lines.contains(null)
      ? dropLines(lines)
      : lines.cast<String>().toList();
  return (kept.join('\n'), dropped.toList());
}

/// The markdown a resolved marker becomes.
String imageMd(String alt, String asset) => '![$alt](assets/$asset)';

/// The marker line for [key] (tests, the fake Claude).
String marker(String key) => markerLine.replaceAll('{key}', key);

/// The marker keys Claude wrote without a usable request.
List<String> unknown(Iterable<String> keys, Map<String, Shot> shots) => [
  for (final key in keys)
    if (!shots.containsKey(key)) key,
];
